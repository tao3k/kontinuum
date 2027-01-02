;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
;;;
;;; Constitutional Law 16 — Pure Reasoning Layer:
;;;   1. Epoch-Coherent 4-Accelerator Defeat Fan-Out (`UC-1a..1c`, `[RED-NEG-UC-1..2]`):
;;;      synchronizes `EpistemicContextDrafter.`, `TraceJitWaveBridge.`,
;;;      `CertifiedSuper32AttentionBank.`, and `HolographicMoeCoRouter.` strictly to
;;;      `DefeatClosure.generation_id` via POO + CLOS-MOP + reactive `slot-observation`.
;;;   2. Cross-Process `KONTGAR1` Selective Hydration & Strict `(model-digest, domain-id,
;;;      closure-gen)` Accelerator Fence (`UC-2a..2c`, `[RED-NEG-UC-3..4]`): separates
;;;      model-agnostic surviving Org truth (always re-tokenized to seed Turn-1 drafter)
;;;      from disposable model-bound trajectories & MoE expert holograms.
;;;   3. Law 1 Shannon Predictive Entropy x Beyond-Bandwidth `BPAT` Regime Arbiter &
;;;      Exact 4B-Dense vs 26B-A4B MoE Beyond-Bandwidth Separation Accounting
;;;      (`UC-3a..3d`, `[RED-NEG-UC-5..6]`).
;;;
;;; Formal Proofs (verified BEFORE code):
;;;   - Pure Lean 4: `UnifiedBeyondBandwidthClosureSafety.lean` (`0 sorry`, `0 axiom`)
;;;   - `LeanPoo.Quint`: `IcsUnifiedBeyondBandwidthClosureSpec.lean` (`8/8 PASS`).
;;;
;;; Strictly pure reasoning layer: ZERO `runtime/*`, ZERO I/O, ZERO Org syntax,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-ref-u32-le u8-put-u64-le! u8-ref-u64-le)
        :tao3k/kontinuum/std/contracts/objects
        "epistemic-context-drafter.ss")

(export
  +unified-accel-bundle-magic+
  +unified-accel-bundle-version+
  (struct-out unified-epoch-coord)
  (struct-out unified-fanout-plan)
  (struct-out unified-regime-decision)
  (struct-out unified-accel-bundle)
  (struct-out unified-hydration-fence-receipt)
  create-unified-epoch-coord
  unified-epoch-accelerator-fresh?
  unified-epoch-all-coherent?
  unified-epoch-admit-draft?
  unified-epoch-admit-super32-anchors?
  unified-epoch-bump-defeat!
  unified-epoch-complete-fanout!
  unified-epoch-filter-surviving-anchors
  unified-select-bpat-regime
  unified-bpat-beyond-bandwidth-stats
  unified-encode-accel-bundle
  unified-decode-and-fence-accel-bundle
  UnifiedAcceleratorEpochCoordinator.
  EpistemicBpatRegimeArbiter.
  unified-arbiter-select-regime unified-arbiter-select-regime$clos-generic)

(def +unified-accel-bundle-magic+   "KONTACC1")
(def +unified-accel-bundle-version+ 1)

;; ============================================================================
;; 1. Epoch-Coherent 4-Accelerator Defeat Fan-Out (`Theorems UC-1a..1c`)
;; ============================================================================

(defstruct unified-epoch-coord
  ((closure-gen          : :fixnum)
   (ctx-drafter-epoch    : :fixnum)
   (trace-jit-epoch      : :fixnum)
   (super32-anchor-epoch : :fixnum)
   (holo-moe-epoch       : :fixnum)
   (defeated-ids         : :list)
   (stale-zombies        : :fixnum)
   (defeated-anchors     : :fixnum)
   (fanouts-completed    : :fixnum)
   (last-observed-slots  : :list))
  transparent: #t
  final: #t)

(defstruct unified-fanout-plan
  ((target-gen          : :fixnum)
   (purge-drafter?      : :boolean)
   (purge-trace-jit?    : :boolean)
   (resync-super32?     : :boolean)
   (clear-holo-moe?     : :boolean)
   (defeated-ids        : :list)
   (observed-deps       : :list))
  transparent: #t
  final: #t)

(def (create-unified-epoch-coord (init-gen : :fixnum := 0)) => unified-epoch-coord
  (let ((g (fxmax 0 init-gen)))
    (make-unified-epoch-coord g g g g g '() 0 0 0 '())))

(def (unified-epoch-accelerator-fresh? (acc-epoch : :fixnum) (closure-gen : :fixnum)) => :boolean
  (fx>= acc-epoch closure-gen))

(def (unified-epoch-all-coherent? (c : unified-epoch-coord)) => :boolean
  (using (s c :- unified-epoch-coord)
    (and (fx>= s.ctx-drafter-epoch s.closure-gen)
         (fx>= s.trace-jit-epoch s.closure-gen)
         (fx>= s.super32-anchor-epoch s.closure-gen)
         (fx>= s.holo-moe-epoch s.closure-gen)
         (fx= s.stale-zombies 0)
         (fx= s.defeated-anchors 0))))

(def (unified-epoch-admit-draft? (c : unified-epoch-coord)) => :boolean
  (using (s c :- unified-epoch-coord)
    (and (fx>= s.ctx-drafter-epoch s.closure-gen)
         (fx>= s.trace-jit-epoch s.closure-gen)
         (fx= s.stale-zombies 0))))

(def (unified-epoch-admit-super32-anchors? (c : unified-epoch-coord)) => :boolean
  (using (s c :- unified-epoch-coord)
    (and (fx>= s.super32-anchor-epoch s.closure-gen)
         (fx= s.defeated-anchors 0))))

(def (%dedup-strings (xs : :list)) => :list
  (let ((ht (make-hash-table)) (out '()))
    (for-each
      (lambda (x)
        (when (and (string? x) (not (hash-key? ht x)))
          (hash-put! ht x #t)
          (set! out (cons x out))))
      xs)
    (reverse out)))

;; Monotonically advance `DefeatClosure` generation and synthesize the reactive
;; 4-accelerator fan-out plan under `:clan/poo/object/slot-observation` (`UC-1a/1b`).
(def (unified-epoch-bump-defeat! (c : unified-epoch-coord)
                                 (newly-defeated-ids : :list)
                                 explicit-gen: (explicit-gen : :fixnum := -1))
  => unified-fanout-plan
  (using (s c :- unified-epoch-coord)
    (let* ((next-gen (if (fx> explicit-gen s.closure-gen)
                       explicit-gen
                       (fx+ s.closure-gen 1)))
           (merged   (%dedup-strings (append s.defeated-ids newly-defeated-ids)))
           (n-new    (length newly-defeated-ids))
           (obs-proto (.o closure-gen: next-gen
                          drafter-epoch: s.ctx-drafter-epoch
                          trace-jit-epoch: s.trace-jit-epoch
                          super32-epoch: s.super32-anchor-epoch
                          holo-moe-epoch: s.holo-moe-epoch))
           (deps '()))
      (set! s.closure-gen next-gen)
      (set! s.defeated-ids merged)
      (when (fx> n-new 0)
        (set! s.stale-zombies (fx+ s.stale-zombies n-new))
        (set! s.defeated-anchors (fx+ s.defeated-anchors n-new)))
      (let-values (((plan observed)
                    (trace-slot-dependencies
                      (lambda ()
                        (let* ((g  (.@ obs-proto closure-gen))
                               (p1 (fx< (.@ obs-proto drafter-epoch) g))
                               (p2 (fx< (.@ obs-proto trace-jit-epoch) g))
                               (p3 (fx< (.@ obs-proto super32-epoch) g))
                               (p4 (fx< (.@ obs-proto holo-moe-epoch) g)))
                          (make-unified-fanout-plan
                            g p1 p2 p3 p4 merged '()))))))
        (set! deps (if (list? observed) observed '()))
        (set! s.last-observed-slots deps)
        (make-unified-fanout-plan
          (unified-fanout-plan-target-gen plan)
          (unified-fanout-plan-purge-drafter? plan)
          (unified-fanout-plan-purge-trace-jit? plan)
          (unified-fanout-plan-resync-super32? plan)
          (unified-fanout-plan-clear-holo-moe? plan)
          merged
          deps)))))

;; Mark atomic 4-accelerator defeat fan-out complete (`Theorem UC-1b/1c`).
(def (unified-epoch-complete-fanout! (c : unified-epoch-coord)) => :boolean
  (using (s c :- unified-epoch-coord)
    (set! s.ctx-drafter-epoch s.closure-gen)
    (set! s.trace-jit-epoch s.closure-gen)
    (set! s.super32-anchor-epoch s.closure-gen)
    (set! s.holo-moe-epoch s.closure-gen)
    (set! s.stale-zombies 0)
    (set! s.defeated-anchors 0)
    (set! s.fanouts-completed (fx+ s.fanouts-completed 1))
    #t))

;; Strip any defeated node IDs from `(node-id . block-idx)` pairs before projecting
;; surviving physical blocks into `CertifiedSuper32AttentionBank.` (`[RED-NEG-UC-2]`).
(def (unified-epoch-filter-surviving-anchors (c : unified-epoch-coord)
                                             (id-block-pairs : :list)) => :list
  (let ((def-ht (make-hash-table))
        (blk-ht (make-hash-table-eqv))
        (out    '()))
    (for-each (lambda (id) (when (string? id) (hash-put! def-ht id #t)))
              (unified-epoch-coord-defeated-ids c))
    (for-each
      (lambda (pr)
        (when (pair? pr)
          (let ((nid (car pr)) (blk (cdr pr)))
            (when (and (string? nid) (fixnum? blk) (fx>= blk 0)
                       (not (hash-key? def-ht nid))
                       (not (hash-key? blk-ht blk)))
              (hash-put! blk-ht blk #t)
              (set! out (cons blk out))))))
      id-block-pairs)
    (reverse out)))

;; ============================================================================
;; 2. Law 1 Beyond-Bandwidth `BPAT` Regime Arbiter & Dense-vs-MoE Accounting
;; ============================================================================

(defstruct unified-regime-decision
  ((regime                 : :symbol)  ;; 'mcone-antichain-parallel | 'grounded-epistemic-1d | 'multi-turn-warm-1d | 'shannon-floor-b1
   (beyond-bandwidth?      : :boolean)
   (prompt-injected?       : :boolean)
   (zero-ulp-exact?        : :boolean)
   (requires-holo-moe?     : :boolean)
   (reason                 : :symbol))
  transparent: #t
  final: #t)

;; Exact executable mirror of `selectBpatRegime` (`Theorems UC-3a..3d`, `[RED-NEG-UC-5..6]`).
(def (unified-select-bpat-regime
       disjoint-cones:     (disjoint-cones : :fixnum := 1)
       dag-acyclic?:       (dag-acyclic? : :boolean := #t)
       prompt-injected?:   (prompt-injected? : :boolean := #f)
       epoch-coherent?:    (epoch-coherent? : :boolean := #t)
       indexed-grounded:   (indexed-grounded : :fixnum := 0)
       admitted-trajs:     (admitted-trajs : :fixnum := 0)
       warm-prefix-reuse:  (warm-prefix-reuse : :fixnum := 0)
       is-moe?:            (is-moe? : :boolean := #f)
       holo-corouter?:     (holo-corouter? : :boolean := #f))
  => unified-regime-decision
  (cond
    (prompt-injected?
     (make-unified-regime-decision
       'shannon-floor-b1 #f #t #t #f 'blocked-prompt-injection))
    ((and (fx>= disjoint-cones 2) dag-acyclic?
          (or (not is-moe?) holo-corouter?))
     (make-unified-regime-decision
       'mcone-antichain-parallel #t #f #t is-moe? 'antichain-parallel-cones))
    ((and epoch-coherent? (or (fx> indexed-grounded 0) (fx> admitted-trajs 0)))
     (make-unified-regime-decision
       'grounded-epistemic-1d #t #f #t #f 'grounded-epistemic-bpat-collapse))
    ((and epoch-coherent? (fx> warm-prefix-reuse 0))
     (make-unified-regime-decision
       'multi-turn-warm-1d #t #f #t #f 'multi-turn-cartridge-reuse))
    (else
     (make-unified-regime-decision
       'shannon-floor-b1 #f #f #t #f
       (cond
         ((and (fx>= disjoint-cones 2) (not dag-acyclic?)) 'blocked-cyclic-dag)
         ((and (fx>= disjoint-cones 2) is-moe? (not holo-corouter?)) 'blocked-unconfined-moe-mcone)
         ((not epoch-coherent?) 'blocked-stale-defeat-epoch)
         (else 'maxwell-cold-shannon-floor))))))

;; Compute honest Law 1 Beyond-Bandwidth `BPAT` metrics (`GB/tok`, effective `GB/s`,
;; reduction factor vs `B=1`, and Dense vs MoE expert-union factor).
(def (unified-bpat-beyond-bandwidth-stats
       (b1-bytes : :flonum)
       (wave-bytes : :flonum)
       (obs-bytes : :flonum)
       (tokens-per-wave : :flonum)
       (measured-tps : :flonum)) => :list
  (let* ((eff-tpw  (flmax 1.0 tokens-per-wave))
         (b1-gb    (fl/ (flmax 1.0 b1-bytes) 1e9))
         (bpat-gb  (fl/ (fl+ (flmax 1.0 wave-bytes) (flmax 0.0 obs-bytes))
                        (fl* eff-tpw 1e9)))
         (red-x    (fl/ b1-gb (flmax 1e-6 bpat-gb)))
         (eff-gbs  (fl* (flmax 0.0 measured-tps) b1-gb)))
    `((b1-active-gb      . ,b1-gb)
      (bpat-gb-per-tok   . ,bpat-gb)
      (bpat-reduction-x  . ,red-x)
      (effective-gbs     . ,eff-gbs)
      (beyond-bandwidth? . ,(fl> red-x 1.05)))))

;; ============================================================================
;; 3. Model-Fenced Disposable Accelerator Bundle Codec (`Theorems UC-2a..2c`)
;; ============================================================================
;; Binary format (`KONTACC1`, zero `eval`, zero JSON):
;;   [0..7]   magic `"KONTACC1"` (8 B)
;;   [8..11]  version u32 = 1
;;   [12..15] closure_gen u32
;;   [16..23] model_fp u64
;;   [24..27] model_digest_len u32
;;   [28..31] domain_id_len u32
;;   [32..35] n_trajs u32
;;   [36..39] n_holo_coords u32
;;   [40..]   model_digest UTF-8 bytes | domain_id UTF-8 bytes |
;;            trajs: for each (u32 len, len * u32 tok_ids) |
;;            holo_coords: for each (u32 layer, u32 expert)

(defstruct unified-accel-bundle
  ((model-digest  : :string)
   (model-fp      : :integer)
   (domain-id     : :string)
   (closure-gen   : :fixnum)
   (trajectories  : :list)    ;; list of `epistemic-trajectory-cartridge`
   (holo-coords   : :list))   ;; list of `(layer . expert)` pairs
  transparent: #t
  final: #t)

(defstruct unified-hydration-fence-receipt
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (admitted-trajs        : :list)
   (admitted-holo-coords  : :list)
   (foreign-traj-rejected : :fixnum)
   (foreign-holo-rejected : :fixnum))
  transparent: #t
  final: #t)

(def (unified-encode-accel-bundle
       (model-digest : :string)
       (model-fp : :integer)
       (domain-id : :string)
       (closure-gen : :fixnum)
       (trajs : :list)
       (holo-coords : :list)) => :u8vector
  (let* ((md-u8  (string->bytes model-digest))
         (dom-u8 (string->bytes domain-id))
         (md-n   (u8vector-length md-u8))
         (dom-n  (u8vector-length dom-u8))
         (vtrajs (let lp ((xs trajs) (acc '()))
                   (if (null? xs) (reverse acc)
                     (let ((t (car xs)))
                       (if (epistemic-trajectory-cartridge? t)
                         (lp (cdr xs)
                             (cons (vector (epistemic-trajectory-cartridge-anchor-tokens t)
                                           (epistemic-trajectory-cartridge-continuation-tokens t)
                                           (epistemic-trajectory-cartridge-verified-hits t))
                                   acc))
                         (lp (cdr xs) acc))))))
         (vcoords (let lp ((xs holo-coords) (acc '()))
                    (if (null? xs) (reverse acc)
                      (let ((pr (car xs)))
                        (if (and (pair? pr) (fixnum? (car pr)) (fixnum? (cdr pr))
                                 (fx>= (car pr) 0) (fx>= (cdr pr) 0))
                          (lp (cdr xs) (cons pr acc))
                          (lp (cdr xs) acc))))))
         (tbytes (let lp ((xs vtrajs) (sum 0))
                   (if (null? xs) sum
                     (let* ((tv (car xs))
                            (al (s32vector-length (vector-ref tv 0)))
                            (cl (s32vector-length (vector-ref tv 1))))
                       (lp (cdr xs) (fx+ sum (fx+ 12 (fx* 4 (fx+ al cl)))))))))
         (cbytes (fx* 8 (length vcoords)))
         (tot    (fx+ 40 (fx+ md-n (fx+ dom-n (fx+ tbytes cbytes)))))
         (out    (make-u8vector tot 0))
         (magic  (string->bytes +unified-accel-bundle-magic+)))
    (subu8vector-move! magic 0 8 out 0)
    (u8-put-u32-le! out 8 +unified-accel-bundle-version+)
    (u8-put-u32-le! out 12 (fxmax 0 closure-gen))
    (u8-put-u64-le! out 16 (bitwise-and model-fp #x7FFFFFFFFFFFFFFF))
    (u8-put-u32-le! out 24 md-n)
    (u8-put-u32-le! out 28 dom-n)
    (u8-put-u32-le! out 32 (length vtrajs))
    (u8-put-u32-le! out 36 (length vcoords))
    (let ((pos 40))
      (when (fx> md-n 0) (subu8vector-move! md-u8 0 md-n out pos))
      (set! pos (fx+ pos md-n))
      (when (fx> dom-n 0) (subu8vector-move! dom-u8 0 dom-n out pos))
      (set! pos (fx+ pos dom-n))
      (for-each
        (lambda (tv)
          (let* ((av (vector-ref tv 0))
                 (cv (vector-ref tv 1))
                 (vh (vector-ref tv 2))
                 (al (s32vector-length av))
                 (cl (s32vector-length cv)))
            (u8-put-u32-le! out pos al)
            (u8-put-u32-le! out (fx+ pos 4) cl)
            (u8-put-u32-le! out (fx+ pos 8) (fxmax 0 vh))
            (set! pos (fx+ pos 12))
            (do ((i 0 (fx+ i 1))) ((fx>= i al))
              (u8-put-u32-le! out pos (fxmax 0 (s32vector-ref av i)))
              (set! pos (fx+ pos 4)))
            (do ((i 0 (fx+ i 1))) ((fx>= i cl))
              (u8-put-u32-le! out pos (fxmax 0 (s32vector-ref cv i)))
              (set! pos (fx+ pos 4)))))
        vtrajs)
      (for-each
        (lambda (pr)
          (u8-put-u32-le! out pos (car pr))
          (u8-put-u32-le! out (fx+ pos 4) (cdr pr))
          (set! pos (fx+ pos 8)))
        vcoords)
      out)))

(def (unified-decode-and-fence-accel-bundle
       (u8 : :u8vector)
       (expected-model-digest : :string)
       (expected-model-fp : :integer)
       (expected-domain-id : :string)
       (min-closure-gen : :fixnum)) => unified-hydration-fence-receipt
  (let ((len (u8vector-length u8)))
    (if (fx< len 40)
      (make-unified-hydration-fence-receipt #f 'truncated-header '() '() 0 0)
      (let* ((mag (bytes->string (subu8vector u8 0 8)))
             (ver (u8-ref-u32-le u8 8))
             (gen (u8-ref-u32-le u8 12))
             (mfp (u8-ref-u64-le u8 16))
             (mdn (u8-ref-u32-le u8 24))
             (dmn (u8-ref-u32-le u8 28))
             (ntr (u8-ref-u32-le u8 32))
             (nho (u8-ref-u32-le u8 36)))
        (cond
          ((not (string=? mag +unified-accel-bundle-magic+))
           (make-unified-hydration-fence-receipt #f 'bad-magic '() '() 0 0))
          ((not (fx= ver +unified-accel-bundle-version+))
           (make-unified-hydration-fence-receipt #f 'unsupported-version '() '() 0 0))
          ((fx> (fx+ 40 (fx+ mdn dmn)) len)
           (make-unified-hydration-fence-receipt #f 'truncated-strings '() '() 0 0))
          (else
           (let* ((src-md  (bytes->string (subu8vector u8 40 (fx+ 40 mdn))))
                  (src-dom (bytes->string (subu8vector u8 (fx+ 40 mdn) (fx+ 40 (fx+ mdn dmn)))))
                  (pos     (fx+ 40 (fx+ mdn dmn))))
             ;; Fail-closed `(model-digest, model-fp, domain-id, closure-gen)` fence (`UC-2b/2c`)!
             (cond
               ((not (string=? src-dom expected-domain-id))
                (make-unified-hydration-fence-receipt #f 'foreign-domain-rejected '() '() ntr nho))
               ((or (not (string=? src-md expected-model-digest))
                    (not (= mfp (bitwise-and expected-model-fp #x7FFFFFFFFFFFFFFF))))
                (make-unified-hydration-fence-receipt #f 'foreign-model-rejected '() '() ntr nho))
               ((fx< gen min-closure-gen)
                (make-unified-hydration-fence-receipt #f 'stale-defeat-epoch-rejected '() '() ntr nho))
               (else
                (let lp-t ((i 0) (p pos) (tacc '()))
                  (if (fx>= i ntr)
                    (if (fx> (fx+ p (fx* 8 nho)) len)
                      (make-unified-hydration-fence-receipt #f 'truncated-hologram '() '() ntr nho)
                      (let lp-h ((j 0) (q p) (hacc '()))
                        (if (fx>= j nho)
                          (make-unified-hydration-fence-receipt
                            #t 'ok (reverse tacc) (reverse hacc) 0 0)
                          (let ((ly (u8-ref-u32-le u8 q))
                                (ex (u8-ref-u32-le u8 (fx+ q 4))))
                            (lp-h (fx+ j 1) (fx+ q 8) (cons (cons ly ex) hacc))))))
                    (if (fx> (fx+ p 12) len)
                      (make-unified-hydration-fence-receipt #f 'truncated-traj-len '() '() ntr nho)
                      (let* ((al  (u8-ref-u32-le u8 p))
                             (cl  (u8-ref-u32-le u8 (fx+ p 4)))
                             (vh  (u8-ref-u32-le u8 (fx+ p 8)))
                             (nb  (fx+ 12 (fx* 4 (fx+ al cl)))))
                        (if (fx> (fx+ p nb) len)
                          (make-unified-hydration-fence-receipt #f 'truncated-traj-body '() '() ntr nho)
                          (let ((av (make-s32vector al 0))
                                (cv (make-s32vector cl 0)))
                            (do ((m 0 (fx+ m 1))) ((fx>= m al))
                              (s32vector-set! av m (u8-ref-u32-le u8 (fx+ p (fx+ 12 (fx* 4 m))))))
                            (do ((m 0 (fx+ m 1))) ((fx>= m cl))
                              (s32vector-set! cv m (u8-ref-u32-le u8 (fx+ p (fx+ 12 (fx* 4 (fx+ al m)))))))
                            (lp-t (fx+ i 1) (fx+ p nb)
                                  (cons (make-epistemic-trajectory-cartridge mfp av cv vh)
                                        tacc)))))))))))))))))

;; ============================================================================
;; 4. Native `:clan/poo/object` + CLOS-MOP Prototypes
;; ============================================================================

(.def (UnifiedAcceleratorEpochCoordinator. self [AlgorithmEngineBase.])
  feature-name:        'law16-unified-4-accelerator-defeat-epoch-coordinator
  implementation-name: 'reactive-slot-observation-defeat-closure-fanout
  zero-ulp-exact?:     #t
  create:              create-unified-epoch-coord
  fresh?:              unified-epoch-accelerator-fresh?
  coherent?:           unified-epoch-all-coherent?
  admit-draft?:        unified-epoch-admit-draft?
  admit-super32?:      unified-epoch-admit-super32-anchors?
  bump-defeat!:        unified-epoch-bump-defeat!
  complete-fanout!:    unified-epoch-complete-fanout!
  filter-anchors:      unified-epoch-filter-surviving-anchors)

(.def (EpistemicBpatRegimeArbiter. self [AlgorithmEngineBase.])
  feature-name:        'law16-shannon-beyond-bandwidth-bpat-regime-arbiter
  implementation-name: 'zero-external-weight-four-regime-bpat-collapse-arbiter
  zero-ulp-exact?:     #t
  endogenous-zero-weight-draft?: #t
  zero-prompt-injection?:       #t
  select-regime:       unified-select-bpat-regime
  bpat-stats:          unified-bpat-beyond-bandwidth-stats
  encode-accel-bundle: unified-encode-accel-bundle
  decode-accel-bundle: unified-decode-and-fence-accel-bundle)

(.defgeneric unified-arbiter-select-regime
  (arbiter disjoint-cones dag-acyclic? prompt-injected? epoch-coherent?
   indexed-grounded admitted-trajs warm-prefix-reuse is-moe? holo-corouter?))

(without-observation
  (lambda ()
    (.defmethod (unified-arbiter-select-regime (a (prototype EpistemicBpatRegimeArbiter.))
                                               disjoint-cones dag-acyclic? prompt-injected?
                                               epoch-coherent? indexed-grounded admitted-trajs
                                               warm-prefix-reuse is-moe? holo-corouter?)
      (unified-select-bpat-regime
        disjoint-cones:    (:- disjoint-cones :fixnum)
        dag-acyclic?:      (:- dag-acyclic? :boolean)
        prompt-injected?:  (:- prompt-injected? :boolean)
        epoch-coherent?:   (:- epoch-coherent? :boolean)
        indexed-grounded:  (:- indexed-grounded :fixnum)
        admitted-trajs:    (:- admitted-trajs :fixnum)
        warm-prefix-reuse: (:- warm-prefix-reuse :fixnum)
        is-moe?:           (:- is-moe? :boolean)
        holo-corouter?:    (:- holo-corouter? :boolean)))))
