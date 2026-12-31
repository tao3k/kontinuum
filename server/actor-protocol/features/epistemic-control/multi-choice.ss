;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0018 Zero-Copy COW Multi-Choice Fan-Out (`n > 1`) Engine
;;; (`server/actor-protocol/features/epistemic-control/multi-choice.ss`):
;;;   - Formal grounding: Quint Spec #26 (`multi_choice_cow_fanout.qnt`,
;;;     8 invariants, 7 adversarial mutants) & Lean 4 Theorems 87--89.
;;;   - Request-private O(1) COW prefix snapshot (`kont_seq_fork_prefix`) after
;;;     leader choice 0 completes prompt prefill `[0..plen-2]`, sharing 100% of
;;;     full prompt KV slabs across all `n` siblings (tenant-isolated even under
;;;     `disable_sharing=true`) so Metal's `lineage_cow4/cow8` clusters all `n`
;;;     choices into a single shared-KV attention wave.
;;;   - Multiplexed OpenAI SSE (`choices: [{"index": k, "delta": ...}]`) with
;;;     per-choice stop/tool zero-leak buffering and aggregated non-streaming
;;;     JSON (`prompt_tokens` counted once, `completion_tokens = sum_k ctoks_k`).
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :std/encoding/json
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-fxbox-try-transition!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-dispatch-default-governor
                 substrate-dispatch-fanout-admissible?)
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-transport-buffered-writer-flush! host-transport-buffered-writer-write-string-utf8))

(export fanout-req-is-leader?
        fanout-req-is-follower?
        fanout-release-snapshot!
        fanout-maybe-snapshot-and-enqueue!
        fanout-check-leaders!
        fanout-admit-follower!
        fanout-on-req-finish!
        multi-choice-metrics
        submit-and-serve-multi! multi-choice-fault-count reset-multi-choice-fault-count!)

(def *multi-choice-fault-count* (make-atomic-fxbox 0))
(def (multi-choice-fault-count) => :fixnum (atomic-fxbox-ref *multi-choice-fault-count* (memory-order acquire)))
(def (reset-multi-choice-fault-count!) => :void (atomic-fxbox-set! *multi-choice-fault-count* 0 (memory-order release)) (void))
(def (%multi-choice-record-fault! _e) (atomic-fxbox-fetch-add! *multi-choice-fault-count* 1 (memory-order relaxed)) (void))

(def *mc-fanout-requests*     (make-atomic-fxbox 0))
(def *mc-choices-served*      (make-atomic-fxbox 0))
(def *mc-prompt-slabs-saved*  (make-atomic-fxbox 0))
(def *mc-pressure-denials*    (make-atomic-fxbox 0))

(def (multi-choice-metrics)
  (hash ("fanout_requests" (atomic-fxbox-ref *mc-fanout-requests* (memory-order acquire)))
        ("choices_served" (atomic-fxbox-ref *mc-choices-served* (memory-order acquire)))
        ("cow_prompt_slabs_saved" (atomic-fxbox-ref *mc-prompt-slabs-saved* (memory-order acquire)))
        ("pressure_denials" (atomic-fxbox-ref *mc-pressure-denials* (memory-order acquire)))))

(def (fanout-req-is-leader? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (let ((fg r.fanout))
      (and fg
           (fx= r.choice-index 0)
           (using (g fg :- fanout-group)
             (and (not g.fanned-out?) (fx>= r.plen 2)))))))

(def (fanout-req-is-follower? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (if (and r.fanout (fx> r.choice-index 0)) #t #f)))

;; Idempotent O(1) release of request-private COW prompt snapshot (Lean Thm 79).
(def (fanout-release-snapshot! (fg : fanout-group))
  => :void
  (using (g fg :- fanout-group)
    (when g.prefix-seq
      (emmu-seq-release-all! g.prefix-seq)
      (set! g.prefix-seq #f))
    (void)))

(def (fanout-cancel-all! (fg : fanout-group) (leader :? gen-req))
  => :void
  (using (g fg :- fanout-group)
    (atomic-fxbox-set! g.aborted? 1 (memory-order release))
    (when leader (req-cancel! leader))
    (for-each
      (lambda ((sib :- gen-req)) (req-cancel! sib))
      g.siblings)
    (void)))

;; Called on the scheduler thread (with `s.q-mutex` UNLOCKED!) once leader
;; choice 0 reaches `prefill-pos >= plen - 1`. Snapshots `[0..plen-2]` in O(1)
;; and enqueues siblings `1..n-1`. Returns `#t` iff fan-out just triggered.
(def (fanout-maybe-snapshot-and-enqueue! (st : server-state) (leader : gen-req) (finish-fn : :procedure))
  => :boolean
  (using ((s st :- server-state)
          (r leader :- gen-req))
    (let ((fg r.fanout))
      (if (or (not fg) (not (fx= r.choice-index 0)))
        #f
        (using (g fg :- fanout-group)
          (if (or g.fanned-out? (fx< r.prefill-pos (fx- r.plen 1)))
            #f
            (begin
              (set! g.fanned-out? #t)
              (cond
               ((or (fx> (atomic-fxbox-ref g.aborted? (memory-order acquire)) 0)
                    g.terminal-reason
                    (not r.seq))
                (let ((rsn (or g.terminal-reason 'cancelled)))
                  (set! g.unforked-count 0)
                  (for-each
                    (lambda ((sib :- gen-req))
                      (set! sib.fanout-forked? #t)
                      (finish-fn s sib rsn))
                    g.siblings)
                  #f))
               ;; Fail closed mid-prefill if ResidencyWaveGuard or MemoryGovernor denied GPU!
               ((let-values (((adm? plvl _vs) (residency-wave-guard-horizon-state)))
                  (not (substrate-dispatch-fanout-admissible?
                         adm? plvl (memory-governor-admit-allowed?) g.n)))
                (atomic-fxbox-fetch-add! *mc-pressure-denials* 1 (memory-order relaxed))
                (.call (substrate-dispatch-default-governor) record-fanout-deny!)
                (set! g.terminal-reason 'oom)
                (atomic-fxbox-try-transition! g.aborted? 0 1)
                (set! g.unforked-count 0)
                (for-each
                  (lambda ((sib :- gen-req))
                    (set! sib.fanout-forked? #t)
                    (finish-fn s sib 'oom))
                  g.siblings)
                #f)
               (else
                (let* ((tpb (fxmax 1 s.tokens-per-block))
                       (prefix-toks (fxmax 1 (fx- r.plen 1)))
                       (keep-blks (fxquotient (fx+ prefix-toks (fx- tpb 1)) tpb))
                       (snap (emmu-seq-fork-prefix r.seq keep-blks)))
                  (if (not snap)
                    (begin
                      (set! g.terminal-reason 'oom)
                      (atomic-fxbox-try-transition! g.aborted? 0 1)
                      (set! g.unforked-count 0)
                      (for-each
                        (lambda ((sib :- gen-req))
                          (set! sib.fanout-forked? #t)
                          (finish-fn s sib 'oom))
                        g.siblings)
                      #f)
                    (let* ((slabs (emmu-seq-block-count snap))
                           (saved (fx* (fxmax 0 (fx- g.n 1)) slabs)))
                      (set! g.prefix-seq snap)
                      (set! g.shared-prompt-slabs slabs)
                      (atomic-fxbox-fetch-add! *mc-fanout-requests* 1 (memory-order relaxed))
                      (atomic-fxbox-fetch-add! *mc-choices-served* g.n (memory-order relaxed))
                      (atomic-fxbox-fetch-add! *mc-prompt-slabs-saved* saved (memory-order relaxed))
                      (with-completion-fifo-gate s.q-mutex
                        (for-each
                          (lambda ((sib :- gen-req))
                            (set! s.pending-reqs (append s.pending-reqs (list sib)))
                            (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed)))
                          g.siblings))
                      (server-ingress-notify! s)
                      #t))))))))))))

;; Check all active requests for multi-choice leaders ready to fan out.
;; Returns list of leader gen-reqs that JUST fanned out on this tick.
(def (fanout-check-leaders! (st : server-state) (active : :list) (finish-fn : :procedure))
  => :list
  (let lp ((xs active :- :list) (fanned '() :- :list))
    => :list
    (if (null? xs)
      fanned
      (let ((r (:- (car xs) gen-req)))
        (if (fanout-maybe-snapshot-and-enqueue! st r finish-fn)
          (lp (cdr xs) (cons r fanned))
          (lp (cdr xs) fanned))))))

;; Admit a multi-choice follower (`choice-index > 0`) via O(1) COW fork from
;; `fg.prefix-seq` (zero redundant prompt prefill, zero physical prompt copy).
(def (fanout-admit-follower! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((fg r.fanout)
           (t-admit (now-s))
           (V (c-kont-model-vocab-size s.model))
           (tpb (fxmax 1 s.tokens-per-block))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2)))
      (set! r.queue-wait-ms (max 0.0 (* (- t-admit r.t-enqueue-s) 1000.0)))
      (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
      (set! r.gpu-union-base (c-kont-engine-gpu-union-active-ms-total s.engine))
      (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
      (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (emmu-bitset-create V)))
          (emmu-bitset-set-all! bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (if (and fg
               (using (g fg :- fanout-group)
                 (and g.prefix-seq (fx>= r.plen 2))))
        (using (g fg :- fanout-group)
          (let* ((prefix-toks (fx- r.plen 1))
                 (keep-blks (fxquotient (fx+ prefix-toks (fx- tpb 1)) tpb))
                 (forked (emmu-seq-fork-prefix g.prefix-seq keep-blks)))
            (set! r.fanout-forked? #t)
            (set! g.unforked-count (fxmax 0 (fx- g.unforked-count 1)))
            (when forked
              (set! r.seq forked)
              (set! r.prefill-pos prefix-toks)
              (set! r.ttl-hit? #t)
              (set! r.ttl-cached prefix-toks))
            (when (fx<= g.unforked-count 0)
              (fanout-release-snapshot! g))))
        (begin
          (set! r.fanout-forked? #t)
          (set! r.seq (emmu-seq-create s.arena max-blks))
          (set! r.prefill-pos 0)))
      (void))))

;; Invoked inside `finish-req!` whenever a choice belonging to a `fanout-group`
;; reaches terminal state. Guarantees Quint #26 `invTerminalZeroLeak` &
;; `invNoOrphanedSiblings` under normal completion, cancel, timeout, or OOM.
(def (fanout-on-req-finish! (st : server-state) (req : gen-req) (reason : :symbol) (finish-fn : :procedure))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((fg r.fanout))
      (when fg
        (using (g fg :- fanout-group)
          ;; Follower finished before ever calling `fanout-admit-follower!` (e.g. cancelled in queue)
          (when (and (fx> r.choice-index 0) (not r.fanout-forked?))
            (set! r.fanout-forked? #t)
            (set! g.unforked-count (fxmax 0 (fx- g.unforked-count 1)))
            (when (fx<= g.unforked-count 0)
              (fanout-release-snapshot! g)))
          ;; On any fault/cancel/timeout/OOM, immediately unpin snapshot & drain siblings!
          (when (memq reason '(cancelled timeout oom))
            (unless g.terminal-reason (set! g.terminal-reason reason))
            (atomic-fxbox-set! g.aborted? 1 (memory-order release))
            (fanout-release-snapshot! g)
            (if (not g.fanned-out?)
              (begin
                (set! g.fanned-out? #t)
                (set! g.unforked-count 0)
                (for-each
                  (lambda ((sib :- gen-req))
                    (unless (eq? sib r)
                      (set! sib.fanout-forked? #t)
                      (finish-fn s sib reason)))
                  g.siblings))
              (for-each
                (lambda ((sib :- gen-req))
                  (unless (eq? sib r) (req-cancel! sib)))
                g.siblings))))))
    (void)))

;; Per-choice streaming SSE state (stored in a vector of length `n`, zero threads).
(defstruct choice-sse-st
  ((mode       :- :symbol)
   (buf-pieces :- :list)
   (pending    :- :string)
   (stopped?   :- :boolean)
   (done?      :- :boolean)
   (info       :- :list))
  final: #t)

(def (%max-stop-holdback-mc (stop-seqs : :list))
  => :fixnum
  (let lp ((xs stop-seqs :- :list) (m 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      (fxmax 0 (fx- m 1))
      (lp (cdr xs) (fxmax m (string-length (:- (car xs) :string)))))))

(def (%build-choice-json (is-chat? : :boolean) (choice-idx : :fixnum) (req-id : :string)
                         (info : :list) tool-spec)
  (let* ((reason (cdr (assq 'reason info)))
         (text (cdr (assq 'text info)))
         (tcalls (and is-chat? tool-spec
                      (extract-openai-tool-calls tool-spec req-id text)))
         (lp-p (assq 'logprob-entries info))
         (lp-obj (and lp-p (pair? (cdr lp-p))
                      (build-openai-logprobs-obj is-chat? (cdr lp-p)))))
    (if is-chat?
      (let* ((has-tc? (and (list? tcalls) (pair? tcalls)))
             (msg (if has-tc?
                    (hash ("role" "assistant")
                          ("content" #!void)
                          ("tool_calls" tcalls))
                    (hash ("role" "assistant")
                          ("content" text))))
             (fin (if has-tc? "tool_calls" (symbol->string reason)))
             (ch (hash ("index" choice-idx)
                       ("message" msg)
                       ("finish_reason" fin))))
        (when lp-obj (hash-put! ch "logprobs" lp-obj))
        ch)
      (let ((ch (hash ("index" choice-idx)
                      ("text" text)
                      ("finish_reason" (symbol->string reason)))))
        (when lp-obj (hash-put! ch "logprobs" lp-obj))
        ch))))

(def (%attach-multi-choice-meta! kont-meta (fg : fanout-group) (infos-vec : :vector))
  (using (g fg :- fanout-group)
    (let* ((n g.n)
           (slabs g.shared-prompt-slabs)
           (per-ctoks
            (let lp ((i (fx- n 1) :- :fixnum) (acc '() :- :list))
              => :list
              (if (fx< i 0) acc
                (let ((inf (vector-ref infos-vec i)))
                  (lp (fx- i 1) (cons (if (pair? inf) (cdr (assq 'n-gen inf)) 0) acc))))))
           (per-passes
            (let lp ((i (fx- n 1) :- :fixnum) (acc '() :- :list))
              => :list
              (if (fx< i 0) acc
                (let ((inf (vector-ref infos-vec i)))
                  (lp (fx- i 1) (cons (if (pair? inf) (cdr (assq 'spec-passes inf)) 0) acc)))))))
      (hash-put! kont-meta "n" n)
      (hash-put! kont-meta "cow_prompt_slabs_shared" slabs)
      (hash-put! kont-meta "cow_prompt_slabs_saved" (fx* (fxmax 0 (fx- n 1)) slabs))
      (hash-put! kont-meta "per_choice_completion_tokens" per-ctoks)
      (hash-put! kont-meta "per_choice_verify_passes" per-passes)
      kont-meta)))

(def (%serve-multi-sync! (st : server-state) resp
                         (is-chat? : :boolean) (req-id : :string)
                         (fg : fanout-group) (leader : gen-req) (plen : :fixnum)
                         c4-receipt tool-spec rf-spec)
  => :void
  (using ((s st :- server-state)
          (g fg :- fanout-group))
    (let* ((n g.n)
           (infos (make-vector n '()))
           (done-vec (make-vector n #f))
           (done-cnt 0)
           (err-reason #f)
           (err-partial 0))
      (let wait-lp ()
        (when (fx< done-cnt n)
          (let* ((item (fanout-pop-event-timeout! g 1.0))
                 (idx (:- (car item) :fixnum))
                 (ev (cdr item)))
            (when (and (fx>= idx 0) (fx< idx n) (eq? (car ev) 'done))
              (unless (vector-ref done-vec idx)
                (let* ((info (cdr ev))
                       (rsn (cdr (assq 'reason info)))
                       (ngen (cdr (assq 'n-gen info))))
                  (vector-set! done-vec idx #t)
                  (vector-set! infos idx info)
                  (set! done-cnt (fx+ done-cnt 1))
                  (when (and (not err-reason) (memq rsn '(oom timeout cancelled)))
                    (set! err-reason rsn)
                    (set! err-partial ngen)
                    (fanout-cancel-all! g leader)))))
            (wait-lp))))
      (cond
       ((eq? err-reason 'timeout)
        (write-openai-error! resp Gateway-Timeout
          "Multi-choice request timed out before completion"
          "timeout_error" "request_timeout" #f
          `(("partial_tokens" . ,err-partial))))
       ((eq? err-reason 'oom)
        (write-openai-error! resp Service-Unavailable
          "KV arena exhausted or sequence exceeds maximum length"
          "server_error" "kv_arena_exhausted_or_seq_too_long"))
       ((eq? err-reason 'cancelled)
        (write-openai-error! resp Service-Unavailable
          "Multi-choice request cancelled before completion"
          "server_error" "request_cancelled"))
       (else
        (let* ((choices
                (let lp ((i (fx- n 1) :- :fixnum) (acc '() :- :list))
                  => :list
                  (if (fx< i 0)
                    acc
                    (lp (fx- i 1)
                        (cons (%build-choice-json is-chat? i req-id (vector-ref infos i) tool-spec)
                              acc)))))
               (total-gen
                (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
                  => :fixnum
                  (if (fx>= i n) acc
                    (lp (fx+ i 1) (fx+ acc (cdr (assq 'n-gen (vector-ref infos i))))))))
               (lead-info (vector-ref infos 0))
               (kont-meta (%attach-multi-choice-meta!
                            (attach-dfa-meta!
                              (build-kont-response-meta lead-info plen c4-receipt 0.0)
                              lead-info rf-spec)
                            g infos)))
          (write-multi-choice-completion-response!
            resp is-chat? req-id s.model-name choices plen total-gen kont-meta)))))))

(def (%serve-multi-sse! (st : server-state) resp
                        (is-chat? : :boolean) (req-id : :string)
                        (fg : fanout-group) (leader : gen-req) (plen : :fixnum)
                        c4-receipt tool-spec rf-spec (include-usage? : :boolean) (stop-seqs : :list))
  => :void
  (using ((s st :- server-state)
          (g fg :- fanout-group))
    (let* ((n g.n)
           (writer (begin-sse-stream! resp))
           (init-mode
            (cond
             ((and is-chat? tool-spec
                   (memq (tool-call-spec-mode tool-spec) '(required forced)))
              'tool)
             ((and is-chat? tool-spec (eq? (tool-call-spec-mode tool-spec) 'auto))
              'matching)
             (else 'prose)))
           (holdback (if (pair? stop-seqs) (%max-stop-holdback-mc stop-seqs) 0))
           (states (make-vector n #f))
           (infos (make-vector n '()))
           (done-cnt 0)
           (sse-ms 0.0)
           (client-dead? #f))
      (def (%emit-prose! (idx : :fixnum) (txt : :string))
        (when (and (not client-dead?) (fx> (string-length txt) 0))
          (let ((tw0 (now-s)))
            (write-sse-chunk! writer req-id txt s.model-name idx is-chat?)
            (set! sse-ms (+ sse-ms (* (- (now-s) tw0) 1000.0))))))
      (let init-lp ((i 0 :- :fixnum))
        (when (fx< i n)
          (vector-set! states i (make-choice-sse-st init-mode '() "" #f #f '()))
          (init-lp (fx+ i 1))))
      (let sloop ()
        (when (fx< done-cnt n)
          (let* ((item (fanout-pop-event-timeout! g 0.25))
                 (idx (:- (car item) :fixnum))
                 (ev (cdr item)))
            (with-catch
              (lambda (_e) (%multi-choice-record-fault! _e)
                (set! client-dead? #t)
                (fanout-cancel-all! g leader))
              (lambda ()
                (cond
                 ((fx< idx 0)
                  (unless client-dead? (write-sse-keepalive! writer)))
                 ((and (fx< idx n) (eq? (car ev) 'token))
                  (let ((piece (:- (cdr ev) :string)))
                    (using (cs (vector-ref states idx) :- choice-sse-st)
                      (cond
                       (cs.stopped? (void))
                       ((or (eq? cs.mode 'tool) (eq? cs.mode 'matching))
                        (set! cs.buf-pieces (cons piece cs.buf-pieces)))
                       ((pair? stop-seqs)
                        (let* ((comb (string-append cs.pending piece))
                               (sidx (find-earliest-stop-index comb stop-seqs)))
                          (if sidx
                            (begin
                              (%emit-prose! idx (substring comb 0 sidx))
                              (set! cs.pending "")
                              (set! cs.stopped? #t))
                            (let ((clen (string-length comb)))
                              (if (fx> clen holdback)
                                (begin
                                  (%emit-prose! idx (substring comb 0 (fx- clen holdback)))
                                  (set! cs.pending (substring comb (fx- clen holdback) clen)))
                                (set! cs.pending comb))))))
                       (else
                        (%emit-prose! idx piece))))))
                 ((and (fx< idx n) (eq? (car ev) 'done))
                  (using (cs (vector-ref states idx) :- choice-sse-st)
                    (unless cs.done?
                      (let* ((info (cdr ev))
                             (reason (cdr (assq 'reason info)))
                             (text (cdr (assq 'text info))))
                        (set! cs.done? #t)
                        (set! cs.info info)
                        (vector-set! infos idx info)
                        (set! done-cnt (fx+ done-cnt 1))
                        (unless client-dead?
                          (if (or (eq? cs.mode 'tool) (eq? cs.mode 'matching))
                            (let* ((raw-text (if (and (string? text) (fx> (string-length text) 0))
                                               text
                                               (apply string-append (reverse cs.buf-pieces))))
                                   (full-text (trim-at-stop-sequences raw-text stop-seqs))
                                   (tcalls (extract-openai-tool-calls tool-spec req-id full-text)))
                              (if tcalls
                                (write-sse-tool-call-deltas! writer req-id s.model-name tcalls #f #f idx)
                                (begin
                                  (%emit-prose! idx full-text)
                                  (write-sse-meta-chunk! writer req-id reason #f s.model-name #f idx is-chat?))))
                            (begin
                              (when (and (not cs.stopped?) (fx> (string-length cs.pending) 0))
                                (%emit-prose! idx (trim-at-stop-sequences cs.pending stop-seqs)))
                              (write-sse-meta-chunk! writer req-id reason #f s.model-name #f idx is-chat?)))))))))))
            (sloop))))
      ;; All N choices have drained cleanly; emit final aggregated usage + kontinuum meta + [DONE].
      (unless client-dead?
        (let* ((total-gen
                (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
                  => :fixnum
                  (if (fx>= i n) acc
                    (lp (fx+ i 1) (fx+ acc (cdr (assq 'n-gen (vector-ref infos i))))))))
               (lead-info (vector-ref infos 0))
               (kont-meta (%attach-multi-choice-meta!
                            (attach-dfa-meta!
                              (build-kont-response-meta lead-info plen c4-receipt sse-ms)
                              lead-info rf-spec)
                            g infos))
               (usage-obj (and include-usage?
                               (hash ("prompt_tokens" plen)
                                     ("completion_tokens" total-gen)
                                     ("total_tokens" (fx+ plen total-gen)))))
               (final-chunk
                (hash ("id" req-id)
                      ("object" (if is-chat? "chat.completion.chunk" "text_completion"))
                      ("created" (now-epoch-s))
                      ("model" s.model-name)
                      ("choices" '())
                      ("kontinuum" kont-meta))))
          (when usage-obj (hash-put! final-chunk "usage" usage-obj))
          (let ((payload (string-append "data: " (json->string final-chunk) "\n\n")))
            (with-catch %multi-choice-record-fault!
              (lambda ()
                (host-transport-buffered-writer-write-string-utf8 writer payload)
                (host-transport-buffered-writer-flush! writer)
                (write-sse-done! writer)))))))))

;; Canonical multi-choice (`n > 1`) submission & serving entrypoint.
;; Shares one read-only compiled `cdfa` across all `n` choices and frees it
;; strictly ONCE in `finally` after every choice has drained from the scheduler.
(def (submit-and-serve-multi! (st : server-state)
                              resp
                              (is-chat? : :boolean)
                              (req-id : :string)
                              (prompt-str : :string)
                              (max-toks : :fixnum)
                              (stream? : :boolean)
                              (n-choices : :fixnum)
                              (ban-substr :? :string)
                              (session-id :? :string)
                              (tool-ttl-ms :? :fixnum)
                              (timeout-ms :? :real)
                              (c4-receipt :~ opt-hash-table?)
                              (producer-key : :string)
                              (spec-w : :fixnum)
                              (spec-b : :fixnum)
                              (ad-cut : :fixnum)
                              (verify-logits? : :boolean)
                              (disable-sharing? : :boolean)
                              tool-spec
                              rf-spec
                              cdfa
                              (dfa-owned? : :boolean)
                              (stop-seqs : :list)
                              (include-usage? : :boolean)
                              (sampling : sampling-params)
                              (priority-boost : :fixnum)
                              (gov #f))
  => :void
  (using (s st :- server-state)
    (try
      ;; Fail closed before building/enqueuing multi-choice fanout under breaker OPEN / critical!
      (let-values (((adm? plvl _vs) (residency-wave-guard-horizon-state)))
        (if (not (substrate-dispatch-fanout-admissible?
                   adm? plvl (memory-governor-admit-allowed?) n-choices))
          (begin
            (atomic-fxbox-fetch-add! *mc-pressure-denials* 1 (memory-order relaxed))
            (.call (substrate-dispatch-default-governor) record-fanout-deny!)
            (write-openai-error! resp Service-Unavailable
              "GPU multi-choice fanout denied under residency pressure"
              "server_error" "residency_pressure"))
          (begin
            (let ((scope-key (if (kv-scope? gov)
                               (kv-scope-composite-scope-key gov)
                               producer-key)))
              (unless disable-sharing?
                (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
                  (kv-tiering-hint-prefetch! s session-id (and (integer? sh) sh) scope-key))))
            (let-values (((leader plen)
                          (build-gen-req s (string-append req-id "-c0") prompt-str max-toks stream?
                                         ban-substr session-id tool-ttl-ms timeout-ms #f c4-receipt
                                         producer-key spec-w spec-b ad-cut verify-logits? disable-sharing?
                                         cdfa #f stop-seqs
                                         (sampling-params-with-choice-seed sampling 0)
                                         priority-boost gov)))
              (let* ((siblings
                      (let lp ((k (fx- n-choices 1) :- :fixnum) (acc '() :- :list))
                        => :list
                        (if (fx<= k 0)
                          acc
                          (let-values (((sib _pl)
                                        (build-gen-req s (string-append req-id "-c" (number->string k))
                                                       prompt-str max-toks stream? ban-substr #f #f
                                                       timeout-ms #f c4-receipt producer-key
                                                       spec-w spec-b ad-cut verify-logits? disable-sharing?
                                                       cdfa #f stop-seqs
                                                       (sampling-params-with-choice-seed sampling k)
                                                       priority-boost gov)))
                            (using (sr sib :- gen-req)
                              (set! sr.choice-index k))
                            (lp (fx- k 1) (cons sib acc))))))
                     (can-share? (fx>= plen 2))
                     (fg (make-fanout-group
                           n-choices plen req-id siblings #f 0
                           (if can-share? (fx- n-choices 1) 0)
                           (not can-share?) #f (make-atomic-fxbox 0)
                           #f #f '())))
                (using (lr leader :- gen-req)
                  (set! lr.choice-index 0)
                  (set! lr.fanout fg)
                  (set! lr.fanout-forked? #t))
                (for-each
                  (lambda ((sib :- gen-req))
                    (set! sib.fanout fg)
                    (set! sib.fanout-forked? (not can-share?)))
                  siblings)
                ;; When plen >= 2, enqueue ONLY leader choice 0 first; siblings enter after O(1) COW snapshot!
                (enqueue-request! s leader)
                (unless can-share?
                  (for-each (lambda ((sib :- gen-req)) (enqueue-request! s sib)) siblings))
                (if stream?
                  (%serve-multi-sse! s resp is-chat? req-id fg leader plen c4-receipt tool-spec rf-spec include-usage? stop-seqs)
                  (%serve-multi-sync! s resp is-chat? req-id fg leader plen c4-receipt tool-spec rf-spec)))))))
      (finally
        (destroy-owned-dfa! cdfa dfa-owned?)))))
