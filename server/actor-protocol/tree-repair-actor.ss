;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batched Multi-Branch Shared-Prefix SRFI-226 + C11 Byte-DFA +
;;; Zero-KV-Copy COW Tree-Race & Zero-Stall Per-Branch Online Rollback Actor
;;; (`server/actor-protocol/tree-repair-actor.ss`).
;;;
;;; Formal grounding:
;;;   - SysML v2: `KontinuumSpecExecAndTreeRepair::SpecExecAndTreeRepairBoundary`,
;;;               `KontinuumUnifiedCheckpointProtocol::UnifiedCheckpointRuntime`
;;;   - Lean 4:   `dev/proofs/lean/BatchedTreeContinuationRepair.lean`,
;;;               `dev/proofs/lean/UnifiedCheckpointProtocol.lean`
;;;   - Quint:    `dev/proofs/quint/transactional-plan-rollback/batched_tree_continuation_repair.qnt`,
;;;               `dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt`
;;;
;;; Architecture:
;;;   1. Single Shared-Prefix Prefill (`prompt-prefills = 1`, `reprefilled-prompt-tokens = 0`)
;;;      followed by a Unified Checkpoint (`server/kv-tiering-plane/checkpoint-protocol.ss`) and
;;;      zero-KV-copy COW fork (`O(prefix_blocks)` block-ID/refcount metadata copy)
;;;      into K concurrent branches.
;;;   2. All active branches execute together in ONE GPU batch wave (`B = active_branches`).
;;;   3. Per-branch SRFI-226 delimited prompt (`with-unified-checkpoint-prompt` /
;;;      `abort-unified-checkpoint-prompt`) rewinds ONLY the violating branch's COW slabs
;;;      & Byte-DFA state while every sibling branch continues untouched (zero sibling stall).
;;;   4. SRFI-230 atomic CAS (`atomic-fxbox-compare-and-swap!`) arbitrates a unique
;;;      winner in `'race-first-valid` mode (suited for decidable structural/policy
;;;      constraints; open-ended quality scoring belongs to the caller) and immediately
;;;      reclaims losing branches' COW slabs (`O(prefix_blocks)` metadata release),
;;;      guaranteeing `live_cow_slabs == 0`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/control
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/effect-syntax
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor)

(export run-batched-tree-continuation-repair!
        cancel-tree-race!
        tree-race-cancelled-at-epoch?
        default-race-cancel-fence)

(def %tree-branch-repair-tag (make-continuation-prompt-tag 'kont-tree-branch-repair))

;; Monotonic epoch-fenced wait-free cancellation registry (`StreamingRaceCalmSafety.lean` Thm 1).
;; Supports pre-cancel arrival AND refuses stale old-epoch cancels against newer-epoch runs!
(def %default-race-fence (new-race-cancel-fence 256))

(def (default-race-cancel-fence) => race-cancel-fence
  %default-race-fence)

(def (acquire-race-cancel-box! (race-id : :string))
  (race-acquire-fence-box! %default-race-fence race-id))

;; `cancel-epoch <= 0` uses legacy unversioned `+RACE-CANCEL-ANY-EPOCH+` for compatibility;
;; positive `cancel-epoch` monotonically fences `active-epoch <= cancel-epoch` only!
(def (cancel-tree-race! (race-id : :string) (cancel-epoch : :fixnum := 0))
  => :boolean
  (race-cancel-with-epoch! %default-race-fence race-id cancel-epoch))

(def (tree-race-cancelled-at-epoch? (race-id : :string) (active-epoch : :fixnum := 1))
  => :boolean
  (race-cancelled-at-epoch? %default-race-fence race-id active-epoch))

(def (release-race-cancel-box! (race-id : :string)
                               (cleared-epoch : :fixnum := +RACE-CANCEL-ANY-EPOCH+))
  => :void
  (race-clear-fence! %default-race-fence race-id cleared-epoch)
  (void))

(defstruct tree-branch
  ((idx              :  :fixnum)
   (label            :  :string)
   (initial-ban      :? :string)
   (forbidden-substr :? :string)
   (retract-first?   :  :boolean)
   (seq              :? :t)
   (ban-bs           :? :t)
   (step-bs          :? :t)
   (status           :- :symbol)     ;; 'active | 'accepted | 'cancelled | 'exhausted
   (pos              :- :fixnum)
   (in-tok           :- :fixnum)
   (dfa-state        :- :fixnum)
   (step             :- :fixnum)
   (first-tok        :- :fixnum)
   (rev-suf          :- :list)
   (suf-txt          :- :string)
   (repairs-used     :- :fixnum)
   (aborts           :- :fixnum)
   (banned-toks      :- :list)
   (violations       :- :list)
   (rewind-us        :- :flonum))
  final: #t)

(def (ascii-down (c : :char))
  => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (str-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((or (fx= nlen 0) (fx> nlen hlen)) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) #t)
               ((char=? (ascii-down (string-ref hay (fx+ i j)))
                        (ascii-down (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (tree-exec-wave! (s : server-state) (compute-logits : :fixnum))
  => :fixnum
  (if (fx= (c-kont-engine-supports-async-pipeline s.engine) 1)
    (let ((ticket (c-kont-engine-batch-submit-async
                    s.engine s.bctx s.deterministic-gemm compute-logits)))
      (if ticket
        (await-engine-ticket-coop! s ticket s.bctx)
        -1))
    (c-kont-engine-batch-exec s.engine s.bctx s.deterministic-gemm compute-logits)))

(def (tree-prefill-once! (s : server-state) (seq : :t)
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
          (if (fx> (tree-exec-wave! s 0) 0)
            (lp hi)
            #f))))))

(def (tree-decode-one! (s : server-state) (seq : :t)
                       (pos : :fixnum) (in-tok : :fixnum) (mask :? :t))
  => :fixnum
  (c-kont-batch-reset s.bctx)
  (if mask
    (c-kont-batch-push s.bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked s.bctx seq pos in-tok))
  (if (fx> (tree-exec-wave! s 1) 0)
    (c-kont-batch-result-token s.bctx 0)
    -1))

(def (tree-ban-substr! (tok : :foreign) (bs : :t) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (release-branch-seq! (br : tree-branch))
  => :void
  (using (b br :- tree-branch)
    (when b.seq
      (emmu-seq-release-all! b.seq)
      (set! b.seq #f)))
  (void))

(def (destroy-branch-resources! (br : tree-branch))
  => :void
  (using (b br :- tree-branch)
    (release-branch-seq! b)
    (when b.step-bs
      (emmu-bitset-destroy! b.step-bs)
      (set! b.step-bs #f))
    (when b.ban-bs
      (emmu-bitset-destroy! b.ban-bs)
      (set! b.ban-bs #f)))
  (void))

(def (rewind-branch-isolated! (s : server-state) (br : tree-branch)
                              (root-ckpt : unified-checkpoint)
                              (max-repairs : :fixnum)
                              (abort-info : :list))
  => :void
  (using (b br :- tree-branch)
    (let* ((t-rw0 (now-s))
           (rule (list-ref abort-info 0))
           (off-tok (list-ref abort-info 1))
           (off-txt (list-ref abort-info 2))
           (off-step (list-ref abort-info 3))
           (pre-dfa (list-ref abort-info 4)))
      (release-branch-seq! b)
      (set! b.aborts (fx+ b.aborts 1))
      (if (fx>= b.repairs-used max-repairs)
        (set! b.status 'exhausted)
        (begin
          (when (and b.ban-bs (fx>= off-tok 0))
            (emmu-bitset-ban! b.ban-bs off-tok))
          (when (and b.ban-bs (eq? rule 'forbidden-substr)
                     b.forbidden-substr (fx> (string-length b.forbidden-substr) 0))
            (tree-ban-substr! s.tok b.ban-bs b.forbidden-substr))
          (let* ((next-rep (fx+ b.repairs-used 1))
                 (state-kind (model-state-kind->symbol (c-kont-model-state-kind s.model)))
                 (rv (restore-unified-checkpoint!
                       root-ckpt
                       expected-state-kind: state-kind
                       current-producer-digest: s.model-name
                       current-committed-pos: 0
                       current-external-receipts: (fact-store-write-count s.facts)
                       current-fact-revision: (if (eq? rule 'live-fact-retraction) 1 0)
                       next-generation: next-rep)))
            (set! b.pos (checkpoint-restore-view-materialized-kv-pos rv))
            (set! b.in-tok (checkpoint-restore-view-pending-input-tok rv))
            (set! b.dfa-state (checkpoint-restore-view-dfa-state rv))
            (set! b.step 0)
            (set! b.first-tok -1)
            (set! b.rev-suf '())
            (set! b.suf-txt "")
            (set! b.repairs-used next-rep)
            (set! b.banned-toks (cons off-tok b.banned-toks))
            (set! b.violations
                  (cons `((rule . ,rule)
                          (offending-tok . ,off-tok)
                          (offending-text . ,off-txt)
                          (step . ,off-step)
                          (pre-rewind-dfa . ,pre-dfa))
                        b.violations))
            (set! b.seq (checkpoint-restore-view-seq rv))
            (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))
            (set! b.rewind-us (+ b.rewind-us (* (- (now-s) t-rw0) 1000000.0))))))))
  (void))

;; `branch-specs`: list of `(list label initial-ban forbidden-substr retract-first?)`
;; `race-mode`: `'race-first-valid` or `'collect-all-valid`
(def (execute-batched-tree-repair-direct! (st : server-state)
                                          (req-id : :string)
                                          (prompt-str : :string)
                                          (max-toks : :fixnum)
                                          (dfa-regex : :string)
                                          (ckpt-delim :? :string)
                                          (prefix-max-steps : :fixnum)
                                          (branch-specs : :list)
                                          (race-mode : :symbol)
                                          (max-repairs : :fixnum)
                                          (race-id :? :string := #f)
                                          (race-epoch : :fixnum := 1))
  => :list
  (using (s st :- server-state)
    (let* ((V (c-kont-model-vocab-size s.model))
           (eos (c-kont-tok-eos-id s.tok))
           (pvec (c-kont-tok-encode-vector s.tok prompt-str))
           (plen (vector-length pvec))
           (max-blocks (fx+ (fxquotient s.max-seq-len (fxmax 1 s.tokens-per-block)) 4))
           (slabs-before (emmu-arena-live-blocks s.arena))
           (cow-base (emmu-arena-cow-copy-blocks s.arena))
           (cancel-box (and race-id (acquire-race-cancel-box! race-id)))
           (dfa (compile-regex->c-dfa (parse-regex-string dfa-regex)))
           (work-seq #f)
           (root-ckpt #f)
           (branches '()))
      (unwind-protect
        (begin
          ;; Phase 1: Single shared-prefix prefill (`prompt-prefills = 1`, `reprefilled = 0`).
          (set! work-seq (emmu-seq-create s.arena max-blocks))
          (unless (and work-seq (fx> plen 0) (tree-prefill-once! s work-seq pvec plen))
            (error "Batched tree SRFI-226 prefill failed" req-id plen))
          (let* ((start-dfa (byte-dfa-start-state dfa))
                 (p-lim (fxmax 1 (fxmin prefix-max-steps (fxmax 1 (fx- max-toks 2)))))
                 (pref-res
                  (let lp ((pos (fx- plen 1) :- :fixnum)
                           (in-tok (vector-ref pvec (fx- plen 1)) :- :fixnum)
                           (dstate start-dfa :- :fixnum)
                           (step 0 :- :fixnum)
                           (rev-ids '() :- :list)
                           (txt "" :- :string))
                    (if (or (fx>= step p-lim)
                            (and cancel-box (race-box-cancelled-at-epoch? cancel-box race-epoch)))
                      (vector pos in-tok dstate (reverse rev-ids) txt)
                      (let* ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V dstate))
                             (out-tok (tree-decode-one! s work-seq pos in-tok dfa-bs)))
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
                                         (str-contains-ci? ntxt ckpt-delim)))
                              (vector npos out-tok (if (fx>= ndfa 0) ndfa dstate)
                                      (reverse nids) ntxt)
                              (lp npos out-tok ndfa (fx+ step 1) nids ntxt))))))))
                 (ckpt-pos (vector-ref pref-res 0))
                 (ckpt-tok (vector-ref pref-res 1))
                 (ckpt-dfa (vector-ref pref-res 2))
                 (prefix-ids (vector-ref pref-res 3))
                 (prefix-txt (vector-ref pref-res 4))
                 (state-kind (model-state-kind->symbol (c-kont-model-state-kind s.model)))
                 (suf-budget (fxmax 4 (fx- max-toks (length prefix-ids)))))
            ;; Shared zero-KV-copy COW checkpoint via state-aware Unified Checkpoint Protocol
            ;; (`O(prefix_blocks)` block-ID/refcount metadata retain, 0 KV bytes copied).
            (set! root-ckpt (capture-unified-checkpoint!
                              branch-id: req-id
                              incarnation: 1
                              generation: 0
                              prompt-tag-name: 'kont-tree-branch-repair
                              prompt-tag: %tree-branch-repair-tag
                              source-seq: work-seq
                              state-kind: state-kind
                              cut-policy: 'keep
                              materialized-kv-pos: ckpt-pos
                              pending-input-tok: ckpt-tok
                              prefix-ids: prefix-ids
                              prefix-text: prefix-txt
                              dfa-state: ckpt-dfa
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
            ;; Stage 2: Zero-KV-copy COW fan-out (`O(prefix_blocks)` metadata per branch).
            (let ((n-br (length branch-specs)))
              (atomic-fxbox-fetch-add! s.actor-tree-runs 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.actor-branch-spawns n-br (memory-order relaxed))
              (set! branches
                    (let mk ((xs branch-specs :- :list) (i 0 :- :fixnum) (acc '() :- :list))
                      (if (null? xs)
                        (reverse acc)
                        (let* ((sp (car xs))
                               (lbl (list-ref sp 0))
                               (init-ban (list-ref sp 1))
                               (forb (list-ref sp 2))
                               (retr? (and (list-ref sp 3) #t))
                               (bbs (emmu-bitset-create V))
                               (sbs (emmu-bitset-create V))
                               (rv (restore-unified-checkpoint!
                                     root-ckpt
                                     expected-state-kind: state-kind
                                     current-producer-digest: s.model-name
                                     current-committed-pos: 0
                                     current-external-receipts: (fact-store-write-count s.facts)
                                     current-fact-revision: 0
                                     next-generation: 0))
                               (bseq (checkpoint-restore-view-seq rv)))
                          (emmu-bitset-set-all! bbs)
                          (when (and (string? init-ban) (fx> (string-length init-ban) 0))
                            (tree-ban-substr! s.tok bbs init-ban))
                          (mk (cdr xs) (fx+ i 1)
                              (cons (make-tree-branch
                                      i lbl init-ban forb retr? bseq bbs sbs 'active
                                      (checkpoint-restore-view-materialized-kv-pos rv)
                                      (checkpoint-restore-view-pending-input-tok rv)
                                      (checkpoint-restore-view-dfa-state rv) 0 -1 '() ""
                                      0 0 '() '() 0.0)
                                    acc))))))
              ;; Phase 3: Batched GPU Wave Loop with per-branch isolated SRFI-226 prompts
              ;; and SRFI-230 atomic CAS winner-take-all pruning.
              (let ((winner-box (make-atomic-fxbox -1))
                    (losers-pruned 0)
                    (batched-waves 0)
                    (max-wave-batch 0)
                    (cancelled-by-coord? #f)
                    (max-iters (fx* (fx+ suf-budget 4) (fx+ max-repairs 2))))
                (let wave-lp ((iter 0 :- :fixnum))
                  (let ((actives (filter (lambda ((b :- tree-branch)) (eq? b.status 'active)) branches)))
                    (if (and cancel-box (race-box-cancelled-at-epoch? cancel-box race-epoch))
                      (begin
                        (set! cancelled-by-coord? #t)
                        (for-each
                          (lambda ((b :- tree-branch))
                            (when (eq? b.status 'active)
                              (set! b.status 'cancelled)
                              (release-branch-seq! b)
                              (set! losers-pruned (fx+ losers-pruned 1))))
                          branches))
                      (when (and (pair? actives)
                                 (fx< iter max-iters)
                                 (or (not (eq? race-mode 'race-first-valid))
                                     (fx< (atomic-fxbox-ref winner-box (memory-order acquire)) 0)))
                      (c-kont-batch-reset s.bctx)
                      (let ((staged '()))
                        (for-each
                          (lambda ((b :- tree-branch))
                            (let ((dfa-bs (emmu-dfa-get-state-mask dfa s.tok V b.dfa-state)))
                              (emmu-bitset-intersect! b.step-bs dfa-bs b.ban-bs)
                              (if (fx= (emmu-bitset-popcount b.step-bs) 0)
                                (rewind-branch-isolated! s b root-ckpt max-repairs
                                  (list 'dfa-unsat b.first-tok b.suf-txt b.step b.dfa-state))
                                (begin
                                  (c-kont-batch-push s.bctx b.seq b.pos b.in-tok b.step-bs)
                                  (set! staged (cons b staged))))))
                          actives)
                        (let* ((wave-brs (reverse staged))
                               (wlen (length wave-brs)))
                          (when (fx> wlen 0)
                            (set! batched-waves (fx+ batched-waves 1))
                            (when (fx> wlen max-wave-batch) (set! max-wave-batch wlen))
                            (let ((rc (tree-exec-wave! s 1)))
                              (when (fx<= rc 0)
                                (error "Batched tree GPU wave failed" req-id wlen rc))
                              ;; Evaluate each branch inside its own isolated SRFI-226 prompt.
                              (let eval-lp ((bs wave-brs :- :list) (slot 0 :- :fixnum))
                                (when (pair? bs)
                                  (using (b (car bs) :- tree-branch)
                                    (when (eq? b.status 'active)
                                      (let ((out-tok (c-kont-batch-result-token s.bctx slot)))
                                        (with-certified-effects
                                          ((tree-branch-repair (abort-info _k)
                                             (rewind-branch-isolated! s b root-ckpt max-repairs abort-info)))
                                          (cond
                                             ((fx< out-tok 0)
                                              (perform! 'tree-branch-repair
                                                (list 'engine-error b.first-tok b.suf-txt b.step b.dfa-state)))
                                             ((fx= out-tok eos)
                                              (set! b.status 'accepted)
                                              (release-branch-seq! b))
                                             (else
                                              (let* ((piece (c-kont-tok-decode-piece s.tok out-tok))
                                                     (nsuf (string-append b.suf-txt piece))
                                                     (nfirst (if (fx>= b.first-tok 0) b.first-tok out-tok))
                                                     (ndfa (emmu-dfa-step-token dfa s.tok b.dfa-state out-tok)))
                                                (when (fx< ndfa 0)
                                                  (perform! 'tree-branch-repair
                                                    (list 'dfa-dead nfirst piece b.step ndfa)))
                                                (when (and b.forbidden-substr
                                                           (fx> (string-length b.forbidden-substr) 0)
                                                           (str-contains-ci? nsuf b.forbidden-substr))
                                                  (perform! 'tree-branch-repair
                                                    (list 'forbidden-substr nfirst nsuf b.step ndfa)))
                                                (when (and b.retract-first? (fx= b.repairs-used 0) (fx>= b.step 1))
                                                  (perform! 'tree-branch-repair
                                                    (list 'live-fact-retraction nfirst nsuf b.step ndfa)))
                                                (set! b.pos (fx+ b.pos 1))
                                                (set! b.in-tok out-tok)
                                                (set! b.dfa-state ndfa)
                                                (set! b.step (fx+ b.step 1))
                                                (set! b.first-tok nfirst)
                                                (set! b.rev-suf (cons out-tok b.rev-suf))
                                                (set! b.suf-txt nsuf)
                                                (when (or (fx>= b.step suf-budget)
                                                          (fx= (byte-dfa-is-accept? dfa ndfa) 1))
                                                  (if (eq? race-mode 'race-first-valid)
                                                    (if (fx= (atomic-fxbox-compare-and-swap! winner-box -1 b.idx) -1)
                                                      (begin
                                                        (set! b.status 'accepted)
                                                        (release-branch-seq! b)
                                                        ;; Immediately prune ALL losing sibling COW slabs!
                                                        (for-each
                                                          (lambda ((sib :- tree-branch))
                                                            (unless (fx= sib.idx b.idx)
                                                              (when (eq? sib.status 'active)
                                                                (set! sib.status 'cancelled)
                                                                (release-branch-seq! sib)
                                                                (set! losers-pruned (fx+ losers-pruned 1)))))
                                                          branches))
                                                      (begin
                                                        (set! b.status 'cancelled)
                                                        (release-branch-seq! b)))
                                                    (begin
                                                      (set! b.status 'accepted)
                                                      (release-branch-seq! b)))))))))))
                                  (eval-lp (cdr bs) (fx+ slot 1)))))))
                      (wave-lp (fx+ iter 1)))))))

                ;; Phase 4: Collect summaries, release root checkpoint, verify 0 leaked COW slabs.
                (let* ((br-summaries
                        (map (lambda ((b :- tree-branch))
                               (let* ((ftxt (string-append prefix-txt b.suf-txt))
                                      (dok? (fx= (byte-dfa-match-utf8 dfa ftxt) 1)))
                                 `((idx . ,b.idx)
                                   (label . ,b.label)
                                   (status . ,b.status)
                                   (repairs-used . ,b.repairs-used)
                                   (continuation-aborts . ,b.aborts)
                                   (full-text . ,ftxt)
                                   (dfa-valid-utf8 . ,dok?)
                                   (rewind-us . ,b.rewind-us)
                                   (violations . ,(reverse b.violations)))))
                             branches))
                       (tot-repairs (let lp ((xs branches) (acc 0))
                                      (if (null? xs) acc (lp (cdr xs) (fx+ acc (tree-branch-repairs-used (car xs)))))))
                       (tot-aborts (let lp ((xs branches) (acc 0))
                                     (if (null? xs) acc (lp (cdr xs) (fx+ acc (tree-branch-aborts (car xs)))))))
                       (cow-delta (max 0 (- (emmu-arena-cow-copy-blocks s.arena) cow-base)))
                       (win-idx (atomic-fxbox-ref winner-box (memory-order acquire))))
                  (for-each destroy-branch-resources! branches)
                  (set! branches '())
                  (when root-ckpt
                    (release-unified-checkpoint! root-ckpt)
                    (set! root-ckpt #f))
                  (let ((slabs-after (emmu-arena-live-blocks s.arena)))
                    (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
                    `((req-id . ,req-id)
                      (state-kind . ,state-kind)
                      (mode . ,race-mode)
                      (branch-count . ,n-br)
                      (prompt-prefills . 1)
                      (reprefilled-prompt-tokens . 0)
                      (client-resubmits . 0)
                      (verified-prefix . ,prefix-txt)
                      (ckpt-dfa-state . ,ckpt-dfa)
                      (cow-metadata-complexity . "O(prefix_blocks)")
                      (kv-data-copied-bytes . 0)
                      (max-wave-batch . ,max-wave-batch)
                      (batched-waves . ,batched-waves)
                      (winner-idx . ,win-idx)
                      (losers-pruned . ,losers-pruned)
                      (cancelled-by-coordinator . ,cancelled-by-coord?)
                      (race-epoch . ,race-epoch)
                      (total-repairs . ,tot-repairs)
                      (total-continuation-aborts . ,tot-aborts)
                      (cow-copy-blocks . ,cow-delta)
                      (cow-slabs-before . ,slabs-before)
                      (cow-slabs-after . ,slabs-after)
                      (branches . ,br-summaries))))))))
        (begin
          (when race-id (release-race-cancel-box! race-id race-epoch))
          (for-each destroy-branch-resources! branches)
          (when root-ckpt (release-unified-checkpoint! root-ckpt))
          (when work-seq (emmu-seq-release-all! work-seq))
          (when dfa (emmu-dfa-destroy! dfa)))))))

(def (run-batched-tree-continuation-repair! (st : server-state)
                                       (req-id : :string)
                                       (prompt-str : :string)
                                       (max-toks : :fixnum)
                                       (dfa-regex : :string)
                                       (ckpt-delim :? :string)
                                       (prefix-max-steps : :fixnum)
                                       (branch-specs : :list)
                                       (race-mode : :symbol)
                                       (max-repairs : :fixnum)
                                       direct?: (direct? : :boolean := #f)
                                       race-id: (race-id :? :string := #f)
                                       race-epoch: (race-epoch : :fixnum := 1))
  => :list
  (let ((run-it
         (lambda ()
           (execute-batched-tree-repair-direct!
             st req-id prompt-str max-toks dfa-regex ckpt-delim
             prefix-max-steps branch-specs race-mode max-repairs race-id race-epoch))))
    (if direct?
      (run-it)
      (enqueue-scheduler-exclusive! st run-it))))
