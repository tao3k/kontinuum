;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Inference Checkpoint Protocol (`runtime/residency/features/checkpoint-protocol/protocol.ss`).
;;;
;;; Codifies the single logical recovery boundary specified in
;;; `docs/architecture/clause-continuation.org`, jointly capturing and validating:
;;;   1. Control flow        : SRFI-226 prompt tag, branch ID, incarnation, generation,
;;;                            revocation flag, and one-shot resume claim guard.
;;;   2. Model recurrent state: C11 COW `kont_seq_t*` handle, state kind
;;;                            (`paged-kv` / `mla-latent` / `ssm-snapshot`),
;;;                            separately tracked `materialized-kv-pos` vs
;;;                            `pending-input-tok` (accounting for the 1-token lag
;;;                            between sampled output and KV forward execution),
;;;                            and exact `prefix-block-count`.
;;;   3. Parser / Byte-DFA   : exact `kont_dfa_t` state ID at the same cut.
;;;   4. Sampler / RNG       : deterministic seed, sampler step counter, sampling mode,
;;;                            and linear custody mode (`audit-0ulp` vs `fast-commodity`).
;;;   5. Fact version / epoch: fact-store revision, live `producer-digest` (weights/PSO),
;;;                            and opaque `kv-scope-key`.
;;;   6. Output & external   : monotonic `committed-output-pos` (never retracted on
;;;      effect boundary       rollback) and monotonic `external-receipt-count`
;;;                            (external tool writes live outside rollback extent and
;;;                            rely on idempotent receipts; in-flight GPU submissions
;;;                            retain independent device pins through fence retirement).
;;;
;;; Complexity & Cost Transparency (matching `csrc/core/arena.c:kont_seq_fork_prefix`):
;;;   - Shared KV tensor data copied at capture/restore: 0 bytes (zero KV data copy).
;;;   - Metadata & refcount cost of `capture` / `restore` / `release`:
;;;     strictly `O(prefix_blocks)` block-ID copy and atomic refcount updates,
;;;     explicitly measured in microseconds and reported alongside `prefix-block-count`.
;;;
;;; Architectural Separation:
;;;   - Control-flow restore (`restore-unified-checkpoint!`) restores runtime state only;
;;;     it does NOT undo external side effects or guarantee semantic repair success.
;;;   - Commit admission (`checkpoint-commit-admissible?`) explicitly separates
;;;     structural syntax acceptance (Byte-DFA) from domain/semantic validator acceptance.

(import "./types.ss"
        :std/control
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
        (interface-out CheckpointProtocolIface)
        make-checkpoint-protocol-iface (struct-out unified-checkpoint)
        (struct-out checkpoint-restore-view)
        (struct-out checkpoint-commit-verdict)
        valid-state-kind?
        model-state-kind->symbol
        capture-unified-checkpoint!
        checkpoint-revoked?
        revoke-unified-checkpoint!
        checkpoint-claim-oneshot!
        checkpoint-can-restore?
        restore-unified-checkpoint!
        checkpoint-commit-admissible?
        release-unified-checkpoint!
        with-unified-checkpoint-prompt
        abort-unified-checkpoint-prompt
        checkpoint->telemetry-alist
        checkpoint-pressure-demotions-count
        make-portable-checkpoint-descriptor
        portable-checkpoint->demand-descriptor
        portable-checkpoint-validate)

(def *ckpt-pressure-demotions* (make-atomic-fxbox 0))

(def (checkpoint-pressure-demotions-count) => :fixnum
  (:- (atomic-fxbox-ref *ckpt-pressure-demotions* (memory-order acquire)) :fixnum))

(def (valid-state-kind? (sk : :symbol))
  => :boolean
  (or (eq? sk 'paged-kv)
      (eq? sk 'mla-latent)
      (eq? sk 'ssm-snapshot)))

;; Canonical mapping from C11 `kont_model_state_kind` integer ABI to symbolic
;; checkpoint state kind (`Kontinuum.Runtime.CheckpointMoeCudaSsm`).
(def (model-state-kind->symbol (sk : :fixnum))
  => :symbol
  (cond
   ((fx= sk 0) 'paged-kv)
   ((fx= sk 1) 'mla-latent)
   ((fx= sk 2) 'ssm-snapshot)
   (else (error "Unsupported model state kind for unified checkpoint" sk))))

(defstruct unified-checkpoint
  ((branch-id              :  :string)
   (incarnation            :  :fixnum)
   (generation             :  :fixnum)
   (prompt-tag-name        :  :symbol)
   (prompt-tag             :~ continuation-prompt-tag?)
   (revoked-flag           :  AtomicFxBox)
   (oneshot-claim          :  AtomicFxBox)
   ;; Model recurrent state (KV / MLA / SSM):
   (kv-seq                 :? :t)
   (state-kind             :  :symbol)     ;; 'paged-kv | 'mla-latent | 'ssm-snapshot
   (cut-policy             :  :symbol)     ;; 'keep | 'replay
   (materialized-kv-pos    :  :fixnum)     ;; last position materialized in KV/SSM slabs
   (pending-input-tok      :  :fixnum)     ;; accepted token awaiting forward pass (-1 if none)
   (prefix-block-count     :  :fixnum)     ;; exact block table length -> O(prefix_blocks) metadata
   (prefix-ids             :  :list)
   (prefix-text            :  :string)
   ;; Parser / Byte-DFA state:
   (dfa-state              :  :fixnum)
   ;; Sampler / RNG state:
   (sampler-seed           :  :integer)
   (sampler-step           :  :fixnum)
   (sampling-mode          :  :symbol)     ;; 'greedy | 'seeded
   (custody-mode           :  :symbol)     ;; 'audit-0ulp | 'fast-commodity
   ;; Fact version, weights/PSO epoch, and isolation scope:
   (fact-revision          :  :fixnum)
   (producer-digest        :  :string)
   (kv-scope-key           :  :string)
   ;; Monotonic output cursor & external-effect boundary:
   (committed-output-pos   :  :fixnum)
   (external-receipt-count :  :fixnum)
   (gpu-fence-pending?     :- :boolean)
   ;; Lifecycle & instrumentation:
   (capture-us             :  :flonum)
   (released-flag          :  AtomicFxBox)
   (released?              :- :boolean))
  final: #t)

(defstruct checkpoint-restore-view
  ((seq                    :? :t)    ;; live COW handle on 'keep; #f on 'replay
   (branch-id              :  :string)
   (incarnation            :  :fixnum)
   (generation             :  :fixnum)
   (state-kind             :  :symbol)
   (cut-policy             :  :symbol)
   (materialized-kv-pos    :  :fixnum)
   (pending-input-tok      :  :fixnum)
   (dfa-state              :  :fixnum)
   (sampler-seed           :  :integer)
   (sampler-step           :  :fixnum)
   (fact-revision          :  :fixnum)
   (committed-output-pos   :  :fixnum)
   (prefix-block-count     :  :fixnum)
   (kv-data-copied-bytes   :  :fixnum)     ;; always 0 on COW prefix fork
   (restore-us             :  :flonum))
  final: #t)

(defstruct checkpoint-commit-verdict
  ((admissible?            :  :boolean)
   (reason                 :  :symbol)     ;; 'ok | 'revoked | 'stale-generation | 'stale-fact-revision
                                           ;; | 'producer-mismatch | 'output-retraction
                                           ;; | 'structural-dfa-invalid | 'semantic-validator-rejected
   (structural-valid?      :  :boolean)
   (semantic-valid?        :  :boolean)
   (new-committed-pos      :  :fixnum))
  final: #t)

(def (checkpoint-revoked? (ckpt : unified-checkpoint))
  => :boolean
  (using (c ckpt :- unified-checkpoint)
    (fx> (atomic-fxbox-ref c.revoked-flag (memory-order acquire)) 0)))

(def (revoke-unified-checkpoint! (ckpt : unified-checkpoint))
  => :void
  (using (c ckpt :- unified-checkpoint)
    (atomic-fxbox-set! c.revoked-flag 1 (memory-order release)))
  (void))

;; Atomic one-shot wait claim (SRFI-230 CAS): succeeds at most once per wait.
(def (checkpoint-claim-oneshot! (ckpt : unified-checkpoint))
  => :boolean
  (using (c ckpt :- unified-checkpoint)
    (and (not c.released?)
         (not (checkpoint-revoked? c))
         (fx= (atomic-fxbox-compare-and-swap! c.oneshot-claim 0 1) 0))))

;; Capture a coherent state-aware checkpoint across all 6 runtime boundaries.
;; Supports both `'keep` (0 KV tensor data copied, `O(prefix_blocks)` COW metadata)
;; and `'replay` (no pinned sequence handle; deferred deterministic prefix rebuild).
;; Rejects incoherent cuts (`committed-output-pos > materialized-kv-pos`, unknown
;; `state-kind`, unknown `cut-policy`, or `'keep` without a live `source-seq`).
(def (capture-unified-checkpoint!
       branch-id: (branch-id : :string)
       incarnation: (incarnation : :fixnum := 1)
       generation: (generation : :fixnum := 0)
       prompt-tag-name: (prompt-tag-name : :symbol := 'kont-unified-checkpoint)
       prompt-tag: (prompt-tag #f)
       source-seq: (source-seq :? :t := #f)
       state-kind: (state-kind : :symbol := 'paged-kv)
       cut-policy: (cut-policy : :symbol := 'keep)
       materialized-kv-pos: (materialized-kv-pos : :fixnum)
       pending-input-tok: (pending-input-tok : :fixnum)
       prefix-ids: (prefix-ids : :list)
       prefix-text: (prefix-text : :string)
       dfa-state: (dfa-state : :fixnum)
       sampler-seed: (sampler-seed : :integer := 0)
       sampler-step: (sampler-step : :fixnum := 0)
       sampling-mode: (sampling-mode : :symbol := 'greedy)
       custody-mode: (custody-mode : :symbol := 'audit-0ulp)
       fact-revision: (fact-revision : :fixnum := 0)
       producer-digest: (producer-digest : :string := "")
       kv-scope-key: (kv-scope-key : :string := "default")
       committed-output-pos: (committed-output-pos : :fixnum := 0)
       external-receipt-count: (external-receipt-count : :fixnum := 0)
       gpu-fence-pending?: (gpu-fence-pending? : :boolean := #f))
  => unified-checkpoint
  (unless (valid-state-kind? state-kind)
    (error "Unified checkpoint requires valid state-kind" branch-id state-kind))
  (unless (or (eq? cut-policy 'keep) (eq? cut-policy 'replay))
    (error "Unified checkpoint requires cut-policy 'keep or 'replay" branch-id cut-policy))
  (when (fx< materialized-kv-pos 0)
    (error "Unified checkpoint requires non-negative materialized-kv-pos"
           branch-id materialized-kv-pos))
  (when (fx> committed-output-pos materialized-kv-pos)
    (error "Unified checkpoint cannot lie before already-committed output cursor"
           branch-id committed-output-pos materialized-kv-pos))
  (when (fx< external-receipt-count 0)
    (error "Unified checkpoint requires non-negative external-receipt-count"
           branch-id external-receipt-count))
  (when (and (eq? cut-policy 'keep) (not source-seq))
    (error "Unified checkpoint 'keep policy requires live source-seq" branch-id))
  ;; runtime invariant: Under high pressure (`lvl >= 2`) or breaker OPEN, demote `'keep`
  ;; HBM pinning automatically to zero-pin `'replay` so no new KV/SSM blocks pin.
  (let* ((eff-policy (:- (let-values (((ag? ma? lvl) (vm-residency-live-state)))
                           (vm-residency-checkpoint-policy cut-policy ag? ma? lvl))
                         :symbol))
         (_ (when (and (eq? cut-policy 'keep) (eq? eff-policy 'replay))
              (atomic-fxbox-fetch-add! *ckpt-pressure-demotions* 1 (memory-order relaxed))
              (vm-residency-governor-record-ckpt-demotion!)))
         (t0 (%ckpt-now-s))
         (forked (if (eq? eff-policy 'keep)
                   (emmu-seq-fork source-seq)
                   #f)))
    (when (and (eq? eff-policy 'keep) (not forked))
      (error "Unified checkpoint COW prefix fork failed" branch-id))
    (let* ((n-blocks (if forked (emmu-seq-block-count forked) 0))
           (cap-us (* (- (%ckpt-now-s) t0) 1000000.0))
           (tag (or prompt-tag (make-continuation-prompt-tag prompt-tag-name))))
      (make-unified-checkpoint
        branch-id incarnation generation prompt-tag-name tag
        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
        forked state-kind eff-policy materialized-kv-pos pending-input-tok
        n-blocks prefix-ids prefix-text
        dfa-state
        sampler-seed sampler-step sampling-mode custody-mode
        fact-revision producer-digest kv-scope-key
        committed-output-pos external-receipt-count gpu-fence-pending?
        cap-us (make-atomic-fxbox 0) #f))))

;; Pre-flight state-aware coherence check before restoring from `ckpt`.
;; Returns `(values ok? reason)`.
(def (checkpoint-can-restore?
       (ckpt : unified-checkpoint)
       expected-state-kind: (exp-kind :? :symbol := #f)
       current-producer-digest: (cur-digest : :string := "")
       current-committed-pos: (cur-committed-pos : :fixnum := 0)
       current-external-receipts: (cur-receipts : :fixnum := 0)
       current-fact-revision: (cur-fact-rev : :fixnum := 0)
       next-generation: (next-gen : :fixnum := 0))
  (using (c ckpt :- unified-checkpoint)
    (cond
     ((or c.released? (and (eq? c.cut-policy 'keep) (not c.kv-seq)))
      (values #f 'checkpoint-released))
     ((checkpoint-revoked? c)
      (values #f 'checkpoint-revoked))
     ((and exp-kind (not (eq? c.state-kind exp-kind)))
      (values #f 'state-kind-mismatch))
     ((and (fx> (string-length c.producer-digest) 0)
           (fx> (string-length cur-digest) 0)
           (not (string=? c.producer-digest cur-digest)))
      (values #f 'producer-digest-mismatch))
     ((fx> cur-committed-pos c.materialized-kv-pos)
      (values #f 'would-retract-committed-output))
     ((fx< cur-receipts c.external-receipt-count)
      (values #f 'external-receipt-monotonicity-violation))
     ((and (not (fx= cur-fact-rev c.fact-revision))
           (fx<= next-gen c.generation))
      (values #f 'fact-change-requires-fresh-generation))
     ;; runtime invariant: `'replay` stays 0-HBM safe; `'keep` COW fork blocked under breaker OPEN.
     ((not (:- (let-values (((ag? ma? lvl) (vm-residency-live-state)))
                 (vm-residency-checkpoint-restore-admissible? c.cut-policy ag? ma? lvl))
               :boolean))
      (values #f 'residency-breaker-open))
     (else
      (values #t 'ok)))))

;; Restore a fresh writable COW branch tail from `ckpt` at the exact logical cut.
;; On `'keep`: performs 0 bytes of KV tensor copy and `O(prefix_blocks)` metadata retains.
;; On `'replay`: validates identical boundary guards and returns `seq = #f` so the
;; caller runs deterministic prefix rebuild.
(def (restore-unified-checkpoint!
       (ckpt : unified-checkpoint)
       expected-state-kind: (exp-kind :? :symbol := #f)
       current-producer-digest: (cur-digest : :string := "")
       current-committed-pos: (cur-committed-pos : :fixnum := 0)
       current-external-receipts: (cur-receipts : :fixnum := 0)
       current-fact-revision: (cur-fact-rev : :fixnum := 0)
       next-generation: (next-gen : :fixnum := 0))
  => checkpoint-restore-view
  (let-values (((ok? reason)
                (checkpoint-can-restore?
                  ckpt
                  expected-state-kind: exp-kind
                  current-producer-digest: cur-digest
                  current-committed-pos: cur-committed-pos
                  current-external-receipts: cur-receipts
                  current-fact-revision: cur-fact-rev
                  next-generation: next-gen)))
    (unless ok?
      (error "Unified checkpoint restore rejected by boundary invariant"
             reason (unified-checkpoint-branch-id ckpt)))
    (using (c ckpt :- unified-checkpoint)
      (let* ((t0 (%ckpt-now-s))
             (kv-handle c.kv-seq)
             (fresh-seq (if (eq? c.cut-policy 'keep)
                          (and kv-handle (emmu-seq-fork kv-handle))
                          #f)))
        (when (and (eq? c.cut-policy 'keep) (not fresh-seq))
          (error "Unified checkpoint COW fork returned NULL" c.branch-id))
        (let* ((rst-us (* (- (%ckpt-now-s) t0) 1000000.0))
               (eff-gen (if (fx> next-gen c.generation) next-gen c.generation))
               (eff-committed (fxmax cur-committed-pos c.committed-output-pos)))
          (make-checkpoint-restore-view
            fresh-seq c.branch-id c.incarnation eff-gen
            c.state-kind c.cut-policy
            c.materialized-kv-pos c.pending-input-tok
            c.dfa-state c.sampler-seed c.sampler-step
            cur-fact-rev eff-committed
            c.prefix-block-count 0 rst-us))))))

;; Authoritative linearization-point commit guard.
;; Separates structural syntax acceptance (`structural-valid?`, e.g. Byte-DFA)
;; from semantic/application acceptance (`semantic-valid?`, e.g. domain validator).
(def (checkpoint-commit-admissible?
       (ckpt : unified-checkpoint)
       branch-generation: (br-gen : :fixnum)
       live-generation: (live-gen : :fixnum)
       observed-fact-revision: (obs-rev : :fixnum)
       live-fact-revision: (live-rev : :fixnum)
       live-producer-digest: (live-digest : :string := "")
       current-committed-pos: (cur-committed : :fixnum := 0)
       candidate-output-pos: (cand-pos : :fixnum)
       structural-valid?: (struct-ok? : :boolean)
       semantic-valid?: (sem-ok? : :boolean))
  => checkpoint-commit-verdict
  (using (c ckpt :- unified-checkpoint)
    (cond
     ((or c.released? (checkpoint-revoked? c))
      (make-checkpoint-commit-verdict #f 'revoked struct-ok? sem-ok? cur-committed))
     ((not (fx= br-gen live-gen))
      (make-checkpoint-commit-verdict #f 'stale-generation struct-ok? sem-ok? cur-committed))
     ((not (fx= obs-rev live-rev))
      (make-checkpoint-commit-verdict #f 'stale-fact-revision struct-ok? sem-ok? cur-committed))
     ((and (fx> (string-length c.producer-digest) 0)
           (fx> (string-length live-digest) 0)
           (not (string=? c.producer-digest live-digest)))
      (make-checkpoint-commit-verdict #f 'producer-mismatch struct-ok? sem-ok? cur-committed))
     ((fx< cand-pos cur-committed)
      (make-checkpoint-commit-verdict #f 'output-retraction struct-ok? sem-ok? cur-committed))
     ((not struct-ok?)
      (make-checkpoint-commit-verdict #f 'structural-dfa-invalid #f sem-ok? cur-committed))
     ((not sem-ok?)
      (make-checkpoint-commit-verdict #f 'semantic-validator-rejected #t #f cur-committed))
     (else
      (make-checkpoint-commit-verdict #t 'ok #t #t cand-pos)))))

;; Idempotent atomic exact-once `O(prefix_blocks)` metadata release of retained checkpoint KV handles.
;; runtime invariant: SRFI-230 CAS on `c.released-flag` closes concurrent double-release UAF race.
;; Returns `(values released-blocks release-us)`.
(def (release-unified-checkpoint! (ckpt : unified-checkpoint))
  (using (c ckpt :- unified-checkpoint)
    (let ((first? (fx= (atomic-fxbox-compare-and-swap!
                         c.released-flag 0 1 (memory-order acquire-release))
                       0)))
      (if (not first?)
        (values 0 0.0)
        (let ((kv-handle c.kv-seq))
          (set! c.kv-seq #f)
          (set! c.released? #t)
          (if (not kv-handle)
            (values 0 0.0)
            (let* ((t0 (%ckpt-now-s))
                   (n (emmu-seq-release-all! kv-handle))
                   (rel-us (* (- (%ckpt-now-s) t0) 1000000.0)))
              (values n rel-us))))))))

(def (with-unified-checkpoint-prompt (_ckpt : unified-checkpoint)
                                     (thunk : :procedure)
                                     (abort-handler : :procedure))
  (with-certified-effects
    ((checkpoint-abort (payload _k)
       (abort-handler payload)))
    (thunk)))

(def (abort-unified-checkpoint-prompt (_ckpt : unified-checkpoint) payload)
  (perform! 'checkpoint-abort payload))

(def (checkpoint->telemetry-alist (ckpt : unified-checkpoint))
  => :list
  (using (c ckpt :- unified-checkpoint)
    `((branch-id . ,c.branch-id)
      (incarnation . ,c.incarnation)
      (generation . ,c.generation)
      (state-kind . ,c.state-kind)
      (cut-policy . ,c.cut-policy)
      (materialized-kv-pos . ,c.materialized-kv-pos)
      (pending-input-tok . ,c.pending-input-tok)
      (prefix-block-count . ,c.prefix-block-count)
      (fork-metadata-complexity . "O(1)-prefix-segment")
      (kv-tensor-data-copy-bytes . 0)
      (dfa-state . ,c.dfa-state)
      (sampler-seed . ,c.sampler-seed)
      (sampler-step . ,c.sampler-step)
      (sampling-mode . ,c.sampling-mode)
      (custody-mode . ,c.custody-mode)
      (fact-revision . ,c.fact-revision)
      (committed-output-pos . ,c.committed-output-pos)
      (external-receipt-count . ,c.external-receipt-count)
      (capture-us . ,c.capture-us)
      (revoked . ,(checkpoint-revoked? c))
      (released . ,c.released?))))

;;; =========================================================================
;;; Wire-Clean Portable Cross-Node Unified Checkpoint Descriptor & Validation
;;; =========================================================================

(def (make-portable-checkpoint-descriptor
       branch-id: (branch-id : :string)
       generation: (generation : :fixnum := 1)
       origin-backend: (origin-backend : :string := "metal")
       state-kind: (state-kind : :symbol := 'paged-kv)
       materialized-kv-pos: (materialized-kv-pos : :fixnum)
       pending-input-tok: (pending-input-tok : :fixnum)
       all-materialized-tokens: (all-materialized-tokens : :list)
       prompt-len: (prompt-len : :fixnum)
       prefix-gen-count: (prefix-gen-count : :fixnum)
       prefix-text: (prefix-text : :string)
       dfa-regex: (dfa-regex : :string)
       dfa-state: (dfa-state : :fixnum)
       sampler-seed: (sampler-seed : :integer := 0)
       sampler-step: (sampler-step : :fixnum := 0)
       sampling-mode: (sampling-mode : :symbol := 'greedy)
       custody-mode: (custody-mode : :symbol := 'audit-0ulp)
       linear-mode: (linear-mode : :string := "audit")
       producer-digest: (producer-digest : :string)
       kv-scope-key: (kv-scope-key : :string)
       fact-revision: (fact-revision : :fixnum := 0)
       committed-output-pos: (committed-output-pos : :fixnum := 0)
       external-receipt-count: (external-receipt-count : :fixnum := 0)
       disk-persisted-blocks: (disk-persisted-blocks : :fixnum := 0)
       capture-ms: (capture-ms : :flonum := 0.0)
       loop-passes: (loop-passes : :fixnum := 1)
       loop-cd-omega: (loop-cd-omega : :flonum := 0.0)
       pass-watermark: (pass-watermark : :fixnum := 1)
       tool-commit-floor: (tool-commit-floor : :fixnum := 0)
       frame-code-digest: (frame-code-digest : :string := "")
       frame-schema-epoch: (frame-schema-epoch : :fixnum := 0)
       demand-read-set: (demand-read-set : :list := '())
       demand-dep-positions: (demand-dep-positions : :list := '())
       demand-opaque-top?: (demand-opaque-top? : :boolean := #f)
       capture-kt: (capture-kt : :fixnum := 0))
  => :list
  (unless (valid-state-kind? state-kind)
    (error "Invalid portable checkpoint state-kind" state-kind))
  `((protocol . portable-unified-checkpoint-v1)
    (branch-id . ,branch-id)
    (generation . ,generation)
    (origin-backend . ,origin-backend)
    (state-kind . ,state-kind)
    (materialized-kv-pos . ,materialized-kv-pos)
    (pending-input-tok . ,pending-input-tok)
    (all-materialized-tokens . ,all-materialized-tokens)
    (prompt-len . ,prompt-len)
    (prefix-gen-count . ,prefix-gen-count)
    (prefix-text . ,prefix-text)
    (dfa-regex . ,dfa-regex)
    (dfa-state . ,dfa-state)
    (sampler-seed . ,sampler-seed)
    (sampler-step . ,sampler-step)
    (sampling-mode . ,sampling-mode)
    (custody-mode . ,custody-mode)
    (linear-mode . ,linear-mode)
    (producer-digest . ,producer-digest)
    (kv-scope-key . ,kv-scope-key)
    (fact-revision . ,fact-revision)
    (committed-output-pos . ,committed-output-pos)
    (external-receipt-count . ,external-receipt-count)
    (disk-persisted-blocks . ,disk-persisted-blocks)
    (capture-ms . ,capture-ms)
    (loop-passes . ,loop-passes)
    (loop-cd-omega . ,loop-cd-omega)
    (pass-watermark . ,pass-watermark)
    (tool-commit-floor . ,tool-commit-floor)
    (frame-code-digest . ,frame-code-digest)
    (frame-schema-epoch . ,frame-schema-epoch)
    (demand-read-set . ,demand-read-set)
    (demand-dep-positions . ,demand-dep-positions)
    (demand-opaque-top? . ,demand-opaque-top?)
    (capture-kt . ,(fxmax 0 capture-kt))))

;; Reconstruct typed `frame-demand-descriptor` from a wire-clean portable descriptor
;; (`TopicDirectoryAffinitySafety.lean` Thm 4).
(def (portable-checkpoint->demand-descriptor (desc : :list)) => frame-demand-descriptor
  (let* ((get (lambda (k d) (let ((p (and (list? desc) (assq k desc)))) (if p (cdr p) d))))
         (rs  (let ((v (get 'demand-read-set '()))) (if (list? v) v '())))
         (dp  (let ((v (get 'demand-dep-positions '()))) (if (list? v) v '())))
         (op? (and (get 'demand-opaque-top? #f) #t))
         (sse (let ((v (get 'committed-output-pos 0))) (if (fixnum? v) (fxmax 0 v) 0)))
         (tf  (let ((v (get 'tool-commit-floor 0))) (if (fixnum? v) (fxmax 0 v) 0)))
         (dig (let ((v (get 'frame-code-digest ""))) (if (string? v) v "")))
         (sep (let ((v (get 'frame-schema-epoch 0))) (if (fixnum? v) (fxmax 0 v) 0))))
    (make-frame-demand-descriptor rs op? (fxmax sse tf) sse tf dig sep '() dp)))

;; Fail-closed pre-flight guard executed on the destination node BEFORE
;; allocating any HBM slab or reading Tier-3 disk.
;; Returns `(values ok? reason)`.
(def (portable-checkpoint-validate
       (desc : :list)
       receiver-requires-0ulp?: (req-0ulp? : :boolean := #t)
       expected-state-kind: (expected-state-kind :? :symbol := #f)
       current-producer-digest: (cur-digest : :string := "")
       current-committed-pos: (cur-committed-pos : :fixnum := 0)
       current-external-receipts: (cur-receipts : :fixnum := 0)
       current-fact-revision: (cur-fact-rev : :fixnum := 0)
       next-generation: (next-gen : :fixnum := 0)
       target-max-passes: (target-max-passes : :fixnum := 0)
       current-tool-commit-floor: (cur-tool-floor : :fixnum := 0)
       expected-frame-code-digest: (exp-frame-digest : :string := "")
       target-min-schema-epoch: (min-schema-epoch : :fixnum := 0)
       target-retracted-keys: (target-retracted-keys : :list := '())
       retract-log-overflowed?: (retract-log-overflowed? : :boolean := #f)
       target-registry: (target-reg #f))
  (let* ((pc-get (lambda (k defval)
                   (let ((p (and (list? desc) (assq k desc))))
                     (if p (cdr p) defval))))
         (proto (pc-get 'protocol #f))
         (d-sk (pc-get 'state-kind #f))
         (custody (pc-get 'custody-mode #f))
         (digest (pc-get 'producer-digest ""))
         (mat-pos (pc-get 'materialized-kv-pos -1))
         (pend-tok (pc-get 'pending-input-tok -1))
         (mat-toks (pc-get 'all-materialized-tokens '()))
         (dfa-st (pc-get 'dfa-state -1))
         (fact-rev (pc-get 'fact-revision 0))
         (gen (pc-get 'generation 0))
         (ckpt-committed (pc-get 'committed-output-pos 0))
         (ckpt-receipts (pc-get 'external-receipt-count 0))
         (ckpt-passes (pc-get 'loop-passes 1))
         (ckpt-watermark (pc-get 'pass-watermark 1))
         (ckpt-tool-floor (pc-get 'tool-commit-floor 0))
         (ckpt-frame-digest (pc-get 'frame-code-digest ""))
         (ckpt-schema-epoch (pc-get 'frame-schema-epoch 0)))
    (cond
     ((not (eq? proto 'portable-unified-checkpoint-v1))
      (values #f 'unsupported-checkpoint-protocol))
     ((or (not (symbol? d-sk)) (not (valid-state-kind? d-sk)))
      (values #f 'invalid-state-kind))
     ((and expected-state-kind (not (eq? d-sk expected-state-kind)))
      (values #f 'state-kind-mismatch))
     ((and req-0ulp? (not (eq? custody 'audit-0ulp)))
      (values #f 'custody-mismatch))
     ((and (string? digest) (fx> (string-length digest) 0)
           (fx> (string-length cur-digest) 0)
           (not (string=? digest cur-digest)))
      (values #f 'producer-digest-mismatch))
     ((or (not (fixnum? mat-pos)) (fx<= mat-pos 0)
          (not (list? mat-toks)) (not (fx= (length mat-toks) mat-pos))
          (not (fixnum? pend-tok)) (fx< pend-tok 0)
          (not (fixnum? dfa-st)) (fx< dfa-st 0))
      (values #f 'malformed-checkpoint-state))
     ((not (rewind-cut-admitted?
             mat-pos
             (fxmax (if (fixnum? ckpt-committed) ckpt-committed 0) cur-committed-pos)
             (fxmax (if (fixnum? ckpt-tool-floor) ckpt-tool-floor 0) cur-tool-floor)))
      (values #f 'would-retract-committed-output))
     ((and (fx> (string-length exp-frame-digest) 0)
           (not (frame-migration-admitted?
                  (make-frame-demand-descriptor
                    '() #f 0 0 0
                    (if (string? ckpt-frame-digest) ckpt-frame-digest "")
                    (if (fixnum? ckpt-schema-epoch) ckpt-schema-epoch 0)
                    '() '())
                  exp-frame-digest
                  (fxmax 0 min-schema-epoch))))
      (values #f 'frame-migration-stamp-rejected))
     ((and (fx= (string-length exp-frame-digest) 0)
           (fx> min-schema-epoch 0)
           (or (not (fixnum? ckpt-schema-epoch)) (fx< ckpt-schema-epoch min-schema-epoch)))
      (values #f 'frame-schema-epoch-stale))
     ((fx< cur-receipts ckpt-receipts)
      (values #f 'external-receipt-monotonicity-violation))
     ((or (not (fixnum? ckpt-passes)) (fx< ckpt-passes 1)
          (not (fixnum? ckpt-watermark)) (fx< ckpt-watermark 1)
          (fx< ckpt-passes ckpt-watermark)
          (and (fx> target-max-passes 0) (fx> ckpt-passes target-max-passes)))
      (values #f 'loop-pass-watermark-violation))
     ((and (not (fx= cur-fact-rev fact-rev))
           (fx<= next-gen gen))
      (values #f 'fact-change-requires-fresh-generation))
     (else
      ;; Cross-node bi-temporal demand + `capture-kt` catch-up (`TopicDirectoryAffinitySafety.lean` Thm 4).
      (let* ((dem     (portable-checkpoint->demand-descriptor desc))
             (has-dep (or (frame-demand-descriptor-opaque-top? dem)
                          (pair? (frame-demand-descriptor-read-set dem))))
             (ckpt-kt (let ((v (pc-get 'capture-kt 0))) (if (fixnum? v) (fxmax 0 v) 0))))
        (if (not has-dep)
          (values #t 'ok)
          (let-values (((reg-keys reg-ov?)
                        (if (continuation-registry? target-reg)
                          (let-values (((_ck ks ov?) (registry-retracts-since target-reg ckpt-kt)))
                            (values ks ov?))
                          (values '() #f))))
            (let* ((all-lost (if (null? reg-keys)
                               target-retracted-keys
                               (append target-retracted-keys reg-keys)))
                   (ov?      (or retract-log-overflowed? reg-ov?))
                   (eff-fl   (fxmax (if (fixnum? ckpt-committed) ckpt-committed 0)
                                    cur-committed-pos
                                    (if (fixnum? ckpt-tool-floor) ckpt-tool-floor 0)
                                    cur-tool-floor)))
              (cond
               ((and ov? (fx<= next-gen gen))
                (values #f 'migrated-demand-log-overflow))
               ((pair? all-lost)
                (let ((pmin (frame-demand-pmin dem all-lost)))
                  (cond
                   ((not pmin) (values #t 'ok))
                   ((fx< (:- pmin :fixnum) eff-fl)
                    (values #f 'migrated-demand-barrier-escalated))
                   ((fx<= next-gen gen)
                    (values #f 'migrated-demand-retracted))
                   (else (values #t 'ok)))))
               (else (values #t 'ok)))))))))))

(def (%ckpt-now-s) => :flonum
  (:- (host-clock-now-s) :flonum))

(defstruct %checkpoint-protocol-adapter () final: #t)

(defmethod {pressure-demotions-count %checkpoint-protocol-adapter}
  (lambda (_self) (checkpoint-pressure-demotions-count)))
(defmethod {valid-state-kind? %checkpoint-protocol-adapter}
  (lambda (_self sk) (valid-state-kind? sk)))
(defmethod {model-state-kind->symbol %checkpoint-protocol-adapter}
  (lambda (_self sk) (model-state-kind->symbol sk)))
(defmethod {revoked? %checkpoint-protocol-adapter}
  (lambda (_self ckpt) (checkpoint-revoked? ckpt)))
(defmethod {revoke! %checkpoint-protocol-adapter}
  (lambda (_self ckpt) (revoke-unified-checkpoint! ckpt)))
(defmethod {claim-oneshot! %checkpoint-protocol-adapter}
  (lambda (_self ckpt) (checkpoint-claim-oneshot! ckpt)))
(defmethod {release! %checkpoint-protocol-adapter}
  (lambda (_self ckpt) (release-unified-checkpoint! ckpt)))
(defmethod {telemetry-alist %checkpoint-protocol-adapter}
  (lambda (_self ckpt) (checkpoint->telemetry-alist ckpt)))
(defmethod {portable->demand-descriptor %checkpoint-protocol-adapter}
  (lambda (_self desc) (portable-checkpoint->demand-descriptor desc)))

(def (make-checkpoint-protocol-iface)
  (CheckpointProtocolIface (make-%checkpoint-protocol-adapter)))
