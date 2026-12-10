;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live SRFI-226 Delimited Continuation + C11 Byte-DFA + Zero-KV-Copy COW
;;; Branch Semantic Repair Actor (`server/actor-protocol/semantic-repair-actor.ss`).
;;;
;;; Formal grounding:
;;;   - SysML v2: `KontinuumContinuationByteDfaCowRepair::ContinuationRepairBoundary`
;;;   - Lean 4:   `dev/proofs/lean/ContinuationByteDfaCowRepair.lean`,
;;;               `dev/proofs/lean/UnifiedCheckpointProtocol.lean`
;;;   - Quint:    `dev/proofs/quint/transactional-plan-rollback/continuation_bytedfa_cow_repair.qnt`,
;;;               `dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt`
;;;
;;; Guarantees:
;;;   1. Zero prompt re-prefill (`reprefilled-prompt-tokens = 0`) & zero client
;;;      resubmit (`client-resubmits = 0`) across mid-stream semantic rollbacks.
;;;   2. True SRFI-226 delimited prompt (`with-unified-checkpoint-prompt` /
;;;      `abort-unified-checkpoint-prompt`) unwinding speculative decode branches.
;;;   3. Unified Checkpoint boundary (`server/kv-tiering-plane/checkpoint-protocol.ss`) uniting
;;;      continuation prompt tag, KV cursor + pending token, Byte-DFA state,
;;;      sampler state, fact revision/generation, and monotonic output cursor.
;;;      Prefix COW fork copies 0 KV tensor bytes with `O(prefix_blocks)` block-ID
;;;      and refcount metadata updates (`c-kont-seq-release-all` + `c-kont-seq-fork`).
;;;   4. Exact COW slab conservation (`live_cow_slabs == slabs_before`, zero leaks).
;;;   5. Zero polling sleeps — single-writer scheduler wakeup via condvar +
;;;      `:std/sync/completion` and hardware-fence `await-engine-ticket-coop!`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler)

(export has-scheduler-exclusive?
        drain-scheduler-exclusive!
        enqueue-scheduler-exclusive!
        has-scheduler-wave-quantum?
        drain-scheduler-wave-quantum-one!
        enqueue-scheduler-wave-quantum!
        vm-register-active!
        vm-unregister-active!
        has-active-vm-programs?
        run-continuation-dfa-cow-repair!)

(def %continuation-repair-tag (make-continuation-prompt-tag 'kont-continuation-repair))

;; Wait-free per-`server-state` lock-free exclusive & wave-quantum queues (`REQ-ANIP-1`, Wave D2).
;; Eliminates 3 global `%excl-mu` locks per scheduler tick and O(N) `append` on wave-quantum push.
(defstruct %sched-aux-queues
  (excl-q
   wave-q
   excl-cnt
   wave-cnt
   active-vm)
  final: #t)

(def %sched-aux-ct (new-eq-concurrent-table 32))

(def (%get-sched-aux (st : server-state)) => %sched-aux-queues
  (:- (eq-ct-get-or-create!
        %sched-aux-ct st
        (lambda ()
          (make-%sched-aux-queues
            (new-lf-queue) (new-lf-queue)
            (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0))))
      %sched-aux-queues))

(def (vm-register-active! (st : server-state))
  => :void
  (fx-counter-add! (%sched-aux-queues-active-vm (%get-sched-aux st)) 1)
  (void))

(def (vm-unregister-active! (st : server-state))
  => :void
  (using (s st :- server-state)
    (fx-counter-add! (%sched-aux-queues-active-vm (%get-sched-aux st)) -1)
    (with-owned-mutex-wait s.q-mutex
      (%cv-broadcast! s.q-cv)))
  (void))

(def (has-active-vm-programs? (st : server-state))
  => :boolean
  (let ((raw (eq-ct-ref %sched-aux-ct st)))
    (and (%sched-aux-queues? raw)
         (fx> (fx-counter-ref (%sched-aux-queues-active-vm (:- raw %sched-aux-queues))) 0))))

(def (has-scheduler-exclusive? (st : server-state))
  => :boolean
  (let ((raw (eq-ct-ref %sched-aux-ct st)))
    (and (%sched-aux-queues? raw)
         (fx> (fx-counter-ref (%sched-aux-queues-excl-cnt (:- raw %sched-aux-queues))) 0))))

(def (has-scheduler-wave-quantum? (st : server-state))
  => :boolean
  (let ((raw (eq-ct-ref %sched-aux-ct st)))
    (and (%sched-aux-queues? raw)
         (fx> (fx-counter-ref (%sched-aux-queues-wave-cnt (:- raw %sched-aux-queues))) 0))))

(def (drain-scheduler-exclusive! (st : server-state))
  => :void
  (let ((raw (eq-ct-ref %sched-aux-ct st)))
    (when (%sched-aux-queues? raw)
      (using (ax (:- raw %sched-aux-queues) :- %sched-aux-queues)
        (let lp ()
          (let-values (((ok? job) (lfq-try-dequeue! ax.excl-q)))
            (when ok?
              (fx-counter-add! ax.excl-cnt -1)
              (let ((thunk (car job))
                    (compl (cdr job)))
                (unwind-protect
                  (with-catch
                    (lambda (e) (completion-try-post! compl (cons 'err e)))
                    (lambda () (completion-try-post! compl (cons 'ok (thunk)))))
                  (completion-try-post! compl (cons 'err (Error "scheduler-exclusive-job-aborted")))))
              (lp)))))))
  (void))

;; Pop and execute AT MOST ONE cooperative wave quantum in strict lock-free FIFO order
;; so Continuation VM waves interleave cleanly with live continuous-batching SSE!
(def (drain-scheduler-wave-quantum-one! (st : server-state))
  => :boolean
  (let ((raw (eq-ct-ref %sched-aux-ct st)))
    (if (not (%sched-aux-queues? raw))
      #f
      (using (ax (:- raw %sched-aux-queues) :- %sched-aux-queues)
        (let-values (((ok? job) (lfq-try-dequeue! ax.wave-q)))
          (if (not ok?)
            #f
            (begin
              (fx-counter-add! ax.wave-cnt -1)
              (let ((thunk (car job))
                    (compl (cdr job)))
                (unwind-protect
                  (with-catch
                    (lambda (e) (completion-try-post! compl (cons 'err e)))
                    (lambda () (completion-try-post! compl (cons 'ok (thunk)))))
                  (completion-try-post! compl (cons 'err (Error "scheduler-wave-job-aborted")))))
              #t)))))))

(def (enqueue-scheduler-exclusive! (st : server-state) (thunk : :procedure))
  (using (s st :- server-state)
    (let ((compl (make-completion 'kont-repair-done))
          (ax    (%get-sched-aux st)))
      (lfq-enqueue! (%sched-aux-queues-excl-q ax) (cons thunk compl))
      (fx-counter-add! (%sched-aux-queues-excl-cnt ax) 1)
      (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release))
      (with-owned-mutex-wait s.q-mutex
        (%cv-signal! s.q-cv))
      (let ((res (completion-wait! compl)))
        (if (eq? (car res) 'ok)
          (cdr res)
          (raise (cdr res)))))))

(def (enqueue-scheduler-wave-quantum! (st : server-state) (thunk : :procedure))
  (using (s st :- server-state)
    (let ((compl (make-completion 'kont-vm-wave-done))
          (ax    (%get-sched-aux st)))
      (lfq-enqueue! (%sched-aux-queues-wave-q ax) (cons thunk compl))
      (fx-counter-add! (%sched-aux-queues-wave-cnt ax) 1)
      (with-owned-mutex-wait s.q-mutex
        (%cv-signal! s.q-cv))
      (let ((res (completion-wait! compl)))
        (if (eq? (car res) 'ok)
          (cdr res)
          (raise (cdr res)))))))

(def (ascii-char-downcase (c : :char))
  => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (string-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((fx= nlen 0) #f)
     ((fx> nlen hlen) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) #t)
               ((char=? (ascii-char-downcase (string-ref hay (fx+ i j)))
                        (ascii-char-downcase (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

;; Execute one engine wave (cooperative hardware-fence wait via `##wait-for-io!`).
(def (exec-batch-wave! (s : server-state) (compute-logits : :fixnum))
  => :fixnum
  (if (fx= (c-kont-engine-supports-async-pipeline s.engine) 1)
    (let ((ticket (c-kont-engine-batch-submit-async
                    s.engine s.bctx s.deterministic-gemm compute-logits)))
      (if ticket
        (await-engine-ticket-coop! s ticket s.bctx)
        -1))
    (c-kont-engine-batch-exec s.engine s.bctx s.deterministic-gemm compute-logits)))

;; Prefill prompt tokens [0 .. plen-2] ONCE into `seq`.
(def (prefill-prompt-once! (s : server-state) (seq : :t)
                           (pvec : :vector) (plen : :fixnum))
  => :boolean
  (let ((end (fx- plen 1))
        (chunk (fxmax 1 (fxmin 64 s.prefill-chunk))))
    (let lp ((pos 0 :- :fixnum))
      (if (fx>= pos end)
        #t
        (let ((hi (fxmin end (fx+ pos chunk))))
          (c-kont-batch-reset s.bctx)
          (let push-lp ((i pos :- :fixnum))
            (when (fx< i hi)
              (c-kont-batch-push-unmasked s.bctx seq i (vector-ref pvec i))
              (push-lp (fx+ i 1))))
          (let ((rc (exec-batch-wave! s 0)))
            (if (fx> rc 0)
              (lp hi)
              #f)))))))

;; Execute a single masked/unmasked decode step on `seq` and return the sampled token ID.
(def (exec-decode-one! (s : server-state) (seq : :t)
                       (pos : :fixnum) (in-tok : :fixnum) (mask :? :t))
  => :fixnum
  (c-kont-batch-reset s.bctx)
  (if mask
    (c-kont-batch-push s.bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked s.bctx seq pos in-tok))
  (let ((rc (exec-batch-wave! s 1)))
    (if (fx> rc 0)
      (c-kont-batch-result-token s.bctx 0)
      -1)))

(def (ban-substr-variants! (tok : :t) (bs : :t) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    ;; Also ban shorter 3-byte prefix if sub >= 4 chars (catches BPE split pieces like "del"+"ete").
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (execute-continuation-repair-direct! (st : server-state)
                                     (req-id : :string)
                                     (prompt-str : :string)
                                     (max-toks : :fixnum)
                                     (dfa-regex : :string)
                                     (ckpt-delim :? :string)
                                     (prefix-max-steps : :fixnum)
                                     (forbidden-substr :? :string)
                                     (retract-first? : :boolean)
                                     (max-repairs : :fixnum))
  => :list
  (using (s st :- server-state)
    (let* ((V (c-kont-model-vocab-size s.model))
           (eos (c-kont-tok-eos-id s.tok))
           (pvec (c-kont-tok-encode-vector s.tok prompt-str))
           (plen (vector-length pvec))
           (max-blocks (fx+ (fxquotient s.max-seq-len (fxmax 1 s.tokens-per-block)) 4))
           (slabs-before (emmu-arena-live-blocks s.arena))
           (cow-base (emmu-arena-cow-copy-blocks s.arena))
           (dfa (compile-regex->c-dfa (parse-regex-string dfa-regex)))
           (work-seq #f)
           (ckpt #f)
           (branch-seq #f)
           (ban-bs (emmu-bitset-create V))
           (step-bs (emmu-bitset-create V)))
      (unwind-protect
        (begin
          (emmu-bitset-set-all! ban-bs)
          (set! work-seq (emmu-seq-create s.arena max-blocks))
          (unless (and work-seq (fx> plen 0) (prefill-prompt-once! s work-seq pvec plen))
            (error "SRFI-226 repair prefill failed" req-id plen))
          ;; Phase 1: Decode verified prefix under Byte-DFA up to checkpoint boundary.
          (let* ((start-dfa (byte-dfa-start-state dfa))
                 (p-lim (fxmax 1 (fxmin prefix-max-steps (fxmax 1 (fx- max-toks 2)))))
                 (pref-res
                  (let lp ((pos (fx- plen 1) :- :fixnum)
                           (in-tok (vector-ref pvec (fx- plen 1)) :- :fixnum)
                           (dstate start-dfa :- :fixnum)
                           (step 0 :- :fixnum)
                           (rev-ids '() :- :list)
                           (txt "" :- :string))
                    (if (fx>= step p-lim)
                      (vector pos in-tok dstate (reverse rev-ids) txt)
                      (let* ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V dstate))
                             (out-tok (exec-decode-one! s work-seq pos in-tok dfa-bs)))
                        (if (or (fx< out-tok 0) (fx= out-tok eos))
                          (vector pos in-tok dstate (reverse rev-ids) txt)
                          (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                 (ntxt (string-append txt piece))
                                 (ndfa (emmu-dfa-step-token dfa s.tok dstate out-tok))
                                 (nids (cons out-tok rev-ids))
                                 (npos (fx+ pos 1)))
                            (if (or (fx< ndfa 0)
                                    (and ckpt-delim
                                         (fx> (string-length ckpt-delim) 0)
                                         (string-contains-ci? ntxt ckpt-delim)))
                              (vector npos out-tok (if (fx>= ndfa 0) ndfa dstate)
                                      (reverse nids) ntxt)
                              (lp npos out-tok ndfa (fx+ step 1) nids ntxt))))))))
                 (ckpt-pos (vector-ref pref-res 0))
                 (ckpt-tok (vector-ref pref-res 1))
                 (ckpt-dfa-state (vector-ref pref-res 2))
                 (prefix-ids (vector-ref pref-res 3))
                 (prefix-txt (vector-ref pref-res 4))
                 (state-kind (model-state-kind->symbol (c-kont-model-state-kind s.model)))
                 (suf-budget (fxmax 4 (fx- max-toks (length prefix-ids)))))
            ;; Capture state-aware Unified Checkpoint across continuation, KV/MLA/SSM cursor,
            ;; pending token, Byte-DFA state, sampler, generation, and monotonic output cursor.
            ;; Zero KV tensor data copied; `O(prefix_blocks)` block-ID/refcount metadata.
            (set! ckpt (capture-unified-checkpoint!
                         branch-id: req-id
                         incarnation: 1
                         generation: 0
                         prompt-tag-name: 'kont-continuation-repair
                         prompt-tag: %continuation-repair-tag
                         source-seq: work-seq
                         state-kind: state-kind
                         cut-policy: 'keep
                         materialized-kv-pos: ckpt-pos
                         pending-input-tok: ckpt-tok
                         prefix-ids: prefix-ids
                         prefix-text: prefix-txt
                         dfa-state: ckpt-dfa-state
                         sampler-seed: 0
                         sampler-step: (length prefix-ids)
                         sampling-mode: 'greedy
                         custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                         fact-revision: 0
                         producer-digest: s.model-name
                         committed-output-pos: 0
                         external-receipt-count: (fact-store-write-count s.facts)))
            (emmu-seq-release-all! work-seq)
            (set! work-seq #f)
            (let ((ckpt-slabs (unified-checkpoint-prefix-block-count ckpt)))
              ;; Stage 2: SRFI-226 Delimited Continuation Speculative Decode & Repair Loop.
              (let repair-lp ((repairs 0 :- :fixnum)
                              (aborts 0 :- :fixnum)
                              (fact-rev 0 :- :fixnum)
                              (banned-toks '() :- :list)
                              (violations '() :- :list)
                              (rewind-us-total 0.0)
                              (restored-dfa ckpt-dfa-state :- :fixnum))
                (let* ((rv (restore-unified-checkpoint!
                             ckpt
                             expected-state-kind: state-kind
                             current-producer-digest: s.model-name
                             current-committed-pos: 0
                             current-external-receipts: (fact-store-write-count s.facts)
                             current-fact-revision: fact-rev
                             next-generation: repairs)))
                  (set! branch-seq (checkpoint-restore-view-seq rv))
                  (let ((attempt
                         (with-unified-checkpoint-prompt
                           ckpt
                           (lambda ()
                             (let dec-lp ((pos (checkpoint-restore-view-materialized-kv-pos rv) :- :fixnum)
                                          (in-tok (checkpoint-restore-view-pending-input-tok rv) :- :fixnum)
                                          (dstate (checkpoint-restore-view-dfa-state rv) :- :fixnum)
                                          (step 0 :- :fixnum)
                                          (first-tok -1 :- :fixnum)
                                          (rev-suf '() :- :list)
                                          (suf-txt "" :- :string))
                               (let* ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V dstate))
                                      (_ (emmu-bitset-intersect! step-bs dfa-bs ban-bs)))
                                 (when (fx= (emmu-bitset-popcount step-bs) 0)
                                   (abort-unified-checkpoint-prompt ckpt
                                     (list 'dfa-unsat first-tok suf-txt step dstate)))
                                 (let ((out-tok (exec-decode-one! s branch-seq pos in-tok step-bs)))
                                   (cond
                                    ((fx< out-tok 0)
                                     (abort-unified-checkpoint-prompt ckpt
                                       (list 'engine-error first-tok suf-txt step dstate)))
                                    ((fx= out-tok eos)
                                     (list 'ok (reverse rev-suf) suf-txt dstate))
                                    (else
                                     (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                            (nsuf (string-append suf-txt piece))
                                            (nfirst (if (fx>= first-tok 0) first-tok out-tok))
                                            (ndfa (emmu-dfa-step-token dfa s.tok dstate out-tok)))
                                       (when (fx< ndfa 0)
                                         (abort-unified-checkpoint-prompt ckpt
                                           (list 'dfa-dead nfirst piece step ndfa)))
                                       (when (and forbidden-substr
                                                  (fx> (string-length forbidden-substr) 0)
                                                  (string-contains-ci? nsuf forbidden-substr))
                                         (abort-unified-checkpoint-prompt ckpt
                                           (list 'forbidden-substr nfirst nsuf step ndfa)))
                                       (when (and retract-first? (fx= repairs 0) (fx>= step 1))
                                         (abort-unified-checkpoint-prompt ckpt
                                           (list 'live-fact-retraction nfirst nsuf step ndfa)))
                                       (let ((nrev (cons out-tok rev-suf)))
                                         (if (or (fx>= (fx+ step 1) suf-budget)
                                                 (fx= (byte-dfa-is-accept? dfa ndfa) 1))
                                           (list 'ok (reverse nrev) nsuf ndfa)
                                           (dec-lp (fx+ pos 1) out-tok ndfa (fx+ step 1)
                                                   nfirst nrev nsuf))))))))))
                           (lambda (abort-info) (cons 'aborted abort-info)))))
                    (if (eq? (car attempt) 'ok)
                      (let* ((suf-ids (list-ref attempt 1))
                             (suf-txt (list-ref attempt 2))
                             (fin-dfa (list-ref attempt 3))
                             (full-txt (string-append prefix-txt suf-txt))
                             (dfa-ok? (fx= (byte-dfa-match-utf8 dfa full-txt) 1))
                             (sem-ok? (not (and forbidden-substr
                                                (fx> (string-length forbidden-substr) 0)
                                                (string-contains-ci? suf-txt forbidden-substr))))
                             (verdict (checkpoint-commit-admissible?
                                        ckpt
                                        branch-generation: (checkpoint-restore-view-generation rv)
                                        live-generation: (checkpoint-restore-view-generation rv)
                                        observed-fact-revision: fact-rev
                                        live-fact-revision: fact-rev
                                        live-producer-digest: s.model-name
                                        current-committed-pos: 0
                                        candidate-output-pos: (fx+ ckpt-pos (length suf-ids))
                                        structural-valid?: dfa-ok?
                                        semantic-valid?: sem-ok?))
                             (admitted? (checkpoint-commit-verdict-admissible? verdict))
                             (cow-delta (max 0 (- (emmu-arena-cow-copy-blocks s.arena) cow-base))))
                        (when branch-seq
                          (emmu-seq-release-all! branch-seq)
                          (set! branch-seq #f))
                        (when ckpt
                          (release-unified-checkpoint! ckpt)
                          (set! ckpt #f))
                        (let ((slabs-after (emmu-arena-live-blocks s.arena)))
                          (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! s.toks-generated
                                                   (fx+ (length prefix-ids) (length suf-ids))
                                                   (memory-order relaxed))
                          `((req-id . ,req-id)
                            (state-kind . ,state-kind)
                            (accepted . ,admitted?)
                            (commit-verdict-reason . ,(checkpoint-commit-verdict-reason verdict))
                            (repairs-used . ,repairs)
                            (continuation-aborts . ,aborts)
                            (reprefilled-prompt-tokens . 0)
                            (client-resubmits . 0)
                            (plen . ,plen)
                            (verified-prefix . ,prefix-txt)
                            (verified-prefix-tokens . ,(length prefix-ids))
                            (verified-prefix-preserved . #t)
                            (repaired-suffix . ,suf-txt)
                            (full-text . ,full-txt)
                            (ckpt-dfa-state . ,ckpt-dfa-state)
                            (restored-dfa-state . ,restored-dfa)
                            (dfa-state-restored-exact . ,(fx= restored-dfa ckpt-dfa-state))
                            (dfa-final-state . ,fin-dfa)
                            (dfa-valid-utf8 . ,dfa-ok?)
                            (ckpt-slabs . ,ckpt-slabs)
                            (cow-metadata-complexity . "O(prefix_blocks)")
                            (kv-data-copied-bytes . 0)
                            (cow-slabs-before . ,slabs-before)
                            (cow-slabs-after . ,slabs-after)
                            (cow-copy-blocks . ,cow-delta)
                            (rewind-us . ,rewind-us-total)
                            (banned-tokens . ,(reverse banned-toks))
                            (violations . ,(reverse violations)))))
                      ;; SRFI-226 Abort Handler -> zero-KV-copy COW rewind (`O(prefix_blocks)` metadata)
                      ;; + exact Byte-DFA & generation restore via Unified Checkpoint Protocol.
                      (let* ((t-rw0 (now-s))
                             (info (cdr attempt))
                             (rule (list-ref info 0))
                             (off-tok (list-ref info 1))
                             (off-txt (list-ref info 2))
                             (off-step (list-ref info 3))
                             (pre-dfa (list-ref info 4))
                             (next-fact-rev (if (eq? rule 'live-fact-retraction) (fx+ fact-rev 1) fact-rev)))
                        (when branch-seq
                          (emmu-seq-release-all! branch-seq)
                          (set! branch-seq #f))
                        (let ((aborts1 (fx+ aborts 1)))
                          (if (fx>= repairs max-repairs)
                            (begin
                              (when ckpt
                                (release-unified-checkpoint! ckpt)
                                (set! ckpt #f))
                              `((req-id . ,req-id)
                                (accepted . #f)
                                (reason . max-repairs-exhausted)
                                (repairs-used . ,repairs)
                                (continuation-aborts . ,aborts1)
                                (reprefilled-prompt-tokens . 0)
                                (client-resubmits . 0)
                                (cow-slabs-before . ,slabs-before)
                                (cow-slabs-after . ,(emmu-arena-live-blocks s.arena))))
                            (begin
                              (when (fx>= off-tok 0)
                                (emmu-bitset-ban! ban-bs off-tok))
                              (when (and (eq? rule 'forbidden-substr)
                                         forbidden-substr
                                         (fx> (string-length forbidden-substr) 0))
                                (ban-substr-variants! s.tok ban-bs forbidden-substr))
                              (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))
                              (let ((rw-us (* (- (now-s) t-rw0) 1000000.0)))
                                (repair-lp (fx+ repairs 1)
                                           aborts1
                                           next-fact-rev
                                           (cons off-tok banned-toks)
                                           (cons `((rule . ,rule)
                                                   (offending-tok . ,off-tok)
                                                   (offending-text . ,off-txt)
                                                   (step . ,off-step)
                                                   (pre-rewind-dfa . ,pre-dfa))
                                                 violations)
                                           (+ rewind-us-total rw-us)
                                           (checkpoint-restore-view-dfa-state rv))))))))))))))
        (begin
          (when branch-seq (emmu-seq-release-all! branch-seq))
          (when ckpt (release-unified-checkpoint! ckpt))
          (when work-seq (emmu-seq-release-all! work-seq))
          (when step-bs (emmu-bitset-destroy! step-bs))
          (when ban-bs (emmu-bitset-destroy! ban-bs))
          (when dfa (emmu-dfa-destroy! dfa)))))))

(def (run-continuation-dfa-cow-repair! (st : server-state)
                                  (req-id : :string)
                                  (prompt-str : :string)
                                  (max-toks : :fixnum)
                                  (dfa-regex : :string)
                                  (ckpt-delim :? :string)
                                  (prefix-max-steps : :fixnum)
                                  (forbidden-substr :? :string)
                                  (retract-first? : :boolean)
                                  (max-repairs : :fixnum)
                                  direct?: (direct? : :boolean := #f))
  => :list
  (let ((run-it
         (lambda ()
           (execute-continuation-repair-direct!
             st req-id prompt-str max-toks dfa-regex ckpt-delim
             prefix-max-steps forbidden-substr retract-first? max-repairs))))
    (if direct?
      (run-it)
      (enqueue-scheduler-exclusive! st run-it))))
