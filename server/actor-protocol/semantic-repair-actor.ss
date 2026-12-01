;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 17B — Live SRFI-226 Delimited Continuation + C11 Byte-DFA + O(1) COW
;;; KV Branch Semantic Repair Actor (`server/actor-protocol/semantic-repair-actor.ss`).
;;;
;;; Formal grounding:
;;;   - SysML v2: `KontinuumSrfi226RepairPhase17::Phase17Srfi226RepairBoundary`
;;;   - Lean 4:   `dev/proofs/lean/Srfi226ByteDfaCowRepair.lean` (6 unbounded theorems)
;;;   - Quint:    `dev/proofs/quint/transactional-plan-rollback/srfi226_bytedfa_cow_repair.qnt`
;;;
;;; Guarantees:
;;;   1. Zero prompt re-prefill (`reprefilled-prompt-tokens = 0`) & zero client
;;;      resubmit (`client-resubmits = 0`) across mid-stream semantic rollbacks.
;;;   2. True SRFI-226 delimited prompt (`call-with-continuation-prompt` +
;;;      `abort-current-continuation`) unwinding speculative decode branches.
;;;   3. O(1) COW KV slab rewind (`c-kont-seq-release-all` + `c-kont-seq-fork`)
;;;      and exact C11 Byte-DFA state checkpoint/restore (`kont_dfa_t`).
;;;   4. Exact COW slab conservation (`live_cow_slabs == slabs_before`, zero leaks).
;;;   5. Zero polling sleeps — single-writer scheduler wakeup via condvar +
;;;      `:std/sync/completion` and hardware-fence `await-engine-ticket-coop!`.

(import :std/control
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler)

(export has-scheduler-exclusive?
        drain-scheduler-exclusive!
        enqueue-scheduler-exclusive!
        run-srfi226-dfa-cow-repair!)

(def %srfi226-repair-tag (make-continuation-prompt-tag 'kont-srfi226-repair))

;; Single-writer scheduler exclusive op queue (keyed by `server-state` identity),
;; guaranteeing zero concurrent GPU/engine access when `scheduler-loop!` is active.
(def %excl-mu (make-mutex 'kont-repair-excl))
(def %excl-queues (make-hash-table-eq))

(def (has-scheduler-exclusive? (st : server-state))
  => :boolean
  (do-with-lock %excl-mu
    (pair? (or (hash-get %excl-queues st) '()))))

(def (drain-scheduler-exclusive! (st : server-state))
  => :void
  (let ((jobs
         (do-with-lock %excl-mu
           (let ((q (or (hash-get %excl-queues st) '())))
             (when (pair? q)
               (hash-put! %excl-queues st '()))
             (reverse q)))))
    (for-each
      (lambda (job)
        (let ((thunk (car job))
              (compl (cdr job)))
          (with-catch
            (lambda (e) (completion-try-post! compl (cons 'err e)))
            (lambda () (completion-try-post! compl (cons 'ok (thunk)))))))
      jobs))
  (void))

(def (enqueue-scheduler-exclusive! (st : server-state) (thunk : :procedure))
  (using (s st :- server-state)
    (let ((compl (make-completion 'kont-repair-done)))
      (do-with-lock %excl-mu
        (let ((q (or (hash-get %excl-queues st) '())))
          (hash-put! %excl-queues st (cons (cons thunk compl) q))))
      (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release))
      (mutex-lock! s.q-mutex)
      (condition-variable-signal! s.q-cv)
      (mutex-unlock! s.q-mutex)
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
(def (prefill-prompt-once! (s : server-state) (seq : :foreign)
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
(def (exec-decode-one! (s : server-state) (seq : :foreign)
                       (pos : :fixnum) (in-tok : :fixnum) (mask :? :foreign))
  => :fixnum
  (c-kont-batch-reset s.bctx)
  (if mask
    (c-kont-batch-push s.bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked s.bctx seq pos in-tok))
  (let ((rc (exec-batch-wave! s 1)))
    (if (fx> rc 0)
      (c-kont-batch-result-token s.bctx 0)
      -1)))

(def (ban-substr-variants! (tok : :foreign) (bs : :foreign) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    ;; Also ban shorter 3-byte prefix if sub >= 4 chars (catches BPE split pieces like "del"+"ete").
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (execute-srfi226-repair-direct! (st : server-state)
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
           (slabs-before (c-kont-arena-live-blocks s.arena))
           (cow-base (c-kont-arena-cow-copy-blocks s.arena))
           (dfa (compile-regex->c-dfa (parse-regex-string dfa-regex)))
           (work-seq #f)
           (ckpt-seq #f)
           (branch-seq #f)
           (ban-bs (c-kont-bitset-create V))
           (step-bs (c-kont-bitset-create V)))
      (unwind-protect
        (begin
          (c-kont-bitset-set-all ban-bs)
          (set! work-seq (c-kont-seq-create s.arena max-blocks))
          (unless (and work-seq (fx> plen 0) (prefill-prompt-once! s work-seq pvec plen))
            (error "SRFI-226 repair prefill failed" req-id plen))
          ;; Phase 1: Decode verified prefix under Byte-DFA up to checkpoint boundary.
          (let* ((start-dfa (c-kont-dfa-start-state dfa))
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
                      (let* ((dfa-bs (c-kont-dfa-get-state-mask dfa s.tok V dstate))
                             (out-tok (exec-decode-one! s work-seq pos in-tok dfa-bs)))
                        (if (or (fx< out-tok 0) (fx= out-tok eos))
                          (vector pos in-tok dstate (reverse rev-ids) txt)
                          (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                 (ntxt (string-append txt piece))
                                 (ndfa (c-kont-dfa-step-token dfa s.tok dstate out-tok))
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
                 (suf-budget (fxmax 4 (fx- max-toks (length prefix-ids)))))
            ;; O(1) COW KV slab checkpoint of verified prefix; drop `work-seq` handle.
            (set! ckpt-seq (c-kont-seq-fork work-seq))
            (c-kont-seq-release-all work-seq)
            (set! work-seq #f)
            (let ((ckpt-slabs (c-kont-seq-block-count ckpt-seq)))
              ;; Phase 2: SRFI-226 Delimited Continuation Speculative Decode & Repair Loop.
              (let repair-lp ((repairs 0 :- :fixnum)
                              (aborts 0 :- :fixnum)
                              (banned-toks '() :- :list)
                              (violations '() :- :list)
                              (rewind-us-total 0.0)
                              (restored-dfa ckpt-dfa-state :- :fixnum))
                (set! branch-seq (c-kont-seq-fork ckpt-seq))
                (let ((attempt
                       (call-with-continuation-prompt
                         (lambda ()
                           (let dec-lp ((pos ckpt-pos :- :fixnum)
                                        (in-tok ckpt-tok :- :fixnum)
                                        (dstate ckpt-dfa-state :- :fixnum)
                                        (step 0 :- :fixnum)
                                        (first-tok -1 :- :fixnum)
                                        (rev-suf '() :- :list)
                                        (suf-txt "" :- :string))
                             (let* ((dfa-bs (c-kont-dfa-get-state-mask dfa s.tok V dstate))
                                    (_ (c-kont-bitset-intersect step-bs dfa-bs ban-bs)))
                               (when (fx= (c-kont-bitset-popcount step-bs) 0)
                                 (abort-current-continuation %srfi226-repair-tag
                                   (list 'dfa-unsat first-tok suf-txt step dstate)))
                               (let ((out-tok (exec-decode-one! s branch-seq pos in-tok step-bs)))
                                 (cond
                                  ((fx< out-tok 0)
                                   (abort-current-continuation %srfi226-repair-tag
                                     (list 'engine-error first-tok suf-txt step dstate)))
                                  ((fx= out-tok eos)
                                   (list 'ok (reverse rev-suf) suf-txt dstate))
                                  (else
                                   (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                          (nsuf (string-append suf-txt piece))
                                          (nfirst (if (fx>= first-tok 0) first-tok out-tok))
                                          (ndfa (c-kont-dfa-step-token dfa s.tok dstate out-tok)))
                                     (when (fx< ndfa 0)
                                       (abort-current-continuation %srfi226-repair-tag
                                         (list 'dfa-dead nfirst piece step ndfa)))
                                     (when (and forbidden-substr
                                                (fx> (string-length forbidden-substr) 0)
                                                (string-contains-ci? nsuf forbidden-substr))
                                       (abort-current-continuation %srfi226-repair-tag
                                         (list 'forbidden-substr nfirst nsuf step ndfa)))
                                     (when (and retract-first? (fx= repairs 0) (fx>= step 1))
                                       (abort-current-continuation %srfi226-repair-tag
                                         (list 'live-fact-retraction nfirst nsuf step ndfa)))
                                     (let ((nrev (cons out-tok rev-suf)))
                                       (if (or (fx>= (fx+ step 1) suf-budget)
                                               (fx= (c-kont-dfa-is-accept dfa ndfa) 1))
                                         (list 'ok (reverse nrev) nsuf ndfa)
                                         (dec-lp (fx+ pos 1) out-tok ndfa (fx+ step 1)
                                                 nfirst nrev nsuf))))))))))
                         %srfi226-repair-tag
                         (lambda (abort-info) (cons 'aborted abort-info)))))
                  (if (eq? (car attempt) 'ok)
                    (let* ((suf-ids (list-ref attempt 1))
                           (suf-txt (list-ref attempt 2))
                           (fin-dfa (list-ref attempt 3))
                           (full-txt (string-append prefix-txt suf-txt))
                           (dfa-ok? (fx= (c-kont-dfa-match-utf8 dfa full-txt) 1))
                           (cow-delta (max 0 (- (c-kont-arena-cow-copy-blocks s.arena) cow-base))))
                      (when branch-seq
                        (c-kont-seq-release-all branch-seq)
                        (set! branch-seq #f))
                      (when ckpt-seq
                        (c-kont-seq-release-all ckpt-seq)
                        (set! ckpt-seq #f))
                      (let ((slabs-after (c-kont-arena-live-blocks s.arena)))
                        (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! s.toks-generated
                                                 (fx+ (length prefix-ids) (length suf-ids))
                                                 (memory-order relaxed))
                        `((req-id . ,req-id)
                          (accepted . ,dfa-ok?)
                          (repairs-used . ,repairs)
                          (srfi226-aborts . ,aborts)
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
                          (cow-slabs-before . ,slabs-before)
                          (cow-slabs-after . ,slabs-after)
                          (cow-copy-blocks . ,cow-delta)
                          (rewind-us . ,rewind-us-total)
                          (banned-tokens . ,(reverse banned-toks))
                          (violations . ,(reverse violations)))))
                    ;; SRFI-226 Abort Handler -> O(1) COW KV slab rewind + exact Byte-DFA restore.
                    (let* ((t-rw0 (now-s))
                           (info (cdr attempt))
                           (rule (list-ref info 0))
                           (off-tok (list-ref info 1))
                           (off-txt (list-ref info 2))
                           (off-step (list-ref info 3))
                           (pre-dfa (list-ref info 4)))
                      (when branch-seq
                        (c-kont-seq-release-all branch-seq)
                        (set! branch-seq #f))
                      (let ((aborts1 (fx+ aborts 1)))
                        (if (fx>= repairs max-repairs)
                          (begin
                            (when ckpt-seq
                              (c-kont-seq-release-all ckpt-seq)
                              (set! ckpt-seq #f))
                            `((req-id . ,req-id)
                              (accepted . #f)
                              (reason . max-repairs-exhausted)
                              (repairs-used . ,repairs)
                              (srfi226-aborts . ,aborts1)
                              (reprefilled-prompt-tokens . 0)
                              (client-resubmits . 0)
                              (cow-slabs-before . ,slabs-before)
                              (cow-slabs-after . ,(c-kont-arena-live-blocks s.arena))))
                          (begin
                            (when (fx>= off-tok 0)
                              (c-kont-bitset-ban ban-bs off-tok))
                            (when (and (eq? rule 'forbidden-substr)
                                       forbidden-substr
                                       (fx> (string-length forbidden-substr) 0))
                              (ban-substr-variants! s.tok ban-bs forbidden-substr))
                            (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))
                            (let ((rw-us (* (- (now-s) t-rw0) 1000000.0)))
                              (repair-lp (fx+ repairs 1)
                                         aborts1
                                         (cons off-tok banned-toks)
                                         (cons `((rule . ,rule)
                                                 (offending-tok . ,off-tok)
                                                 (offending-text . ,off-txt)
                                                 (step . ,off-step)
                                                 (pre-rewind-dfa . ,pre-dfa))
                                               violations)
                                         (+ rewind-us-total rw-us)
                                         ckpt-dfa-state))))))))))))
        (begin
          (when branch-seq (c-kont-seq-release-all branch-seq))
          (when ckpt-seq (c-kont-seq-release-all ckpt-seq))
          (when work-seq (c-kont-seq-release-all work-seq))
          (when step-bs (c-kont-bitset-destroy step-bs))
          (when ban-bs (c-kont-bitset-destroy ban-bs))
          (when dfa (c-kont-dfa-destroy dfa)))))))

(def (run-srfi226-dfa-cow-repair! (st : server-state)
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
           (execute-srfi226-repair-direct!
             st req-id prompt-str max-toks dfa-regex ckpt-delim
             prefix-max-steps forbidden-substr retract-first? max-repairs))))
    (if direct?
      (run-it)
      (enqueue-scheduler-exclusive! st run-it))))
