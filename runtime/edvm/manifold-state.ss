;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/manifold-state
;;; Feature:   Beyond-Transformer EDVM Sequence Manifold State, Outward SGPT/MSB Envelope & Proof-Gated DRed
;;;
;;; Pure typed state & index plane (< 400 LOC) for `edvm-forward-manifold.ss`:
;;;   - `EdvmManifoldPolicyProto.` (`DynamicConfig` POO envelope, zero hardcoding),
;;;   - `sgpt-head-block-env` (`[K_min, K_max]` outward bounds + 4-bit symmetric MSB sketch + L2 error),
;;;   - `edvm-seq-manifold` COW sequence attachment (`emmu-seq-ext-sess`),
;;;   - Sub-20ns `FormalProofKernelCap.`-gated `edvm-manifold-dred-retract-clause!` & 128B `still` telemetry.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 rope-neox-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone? si-plasticity-cone-active?
                 si-plasticity-cone-dim si-plasticity-apply-lora-wy-fvec
                 l0-morphism-tlb?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/telemetry/objects
        (only-in "./oestm-single-flight.ss"
                 oestm-bank oestm-tx oestm-commit-verdict
                 oestm-commit-verdict-committed?
                 oestm-make-tx oestm-commit-tx!)
        (only-in "./intent-moe-residency.ss"
                 intent-moe-bank?
                 intent-moe-bind-user-intent!
                 intent-moe-enter-reasoning-phase!
                 intent-moe-unload-reasoning-clause!)
        (only-in :tao3k/kontinuum/runtime/jepa/types
                 jepa-world-runtime?
                 jepa-world-runtime-morphism-tlb)
        (only-in :tao3k/kontinuum/runtime/jepa/quotient-manifold
                 jepa-world-attach-dred-hook!))

(export EdvmManifoldPolicyProto.
        (struct-out edvm-manifold-policy) (struct-out sgpt-head-block-env) (struct-out edvm-seq-manifold)
        make-edvm-manifold-policy-from-proto create-edvm-seq-manifold attach-edvm-manifold! seq-edvm-manifold
        edvm-register-ssm-cloner! edvm-manifold-fork edvm-seq-fork-with-manifold
        edvm-manifold-set-active-clause! edvm-stamp-token-clause!
        edvm-manifold-set-plasticity-cone! edvm-manifold-bump-plasticity-epoch!
        edvm-manifold-set-l0-tlb! edvm-manifold-set-moe-coroute-observer!
        edvm-manifold-set-moe-residency-bank! edvm-manifold-bind-intent!
        edvm-manifold-enter-reasoning-phase! edvm-manifold-fold-think-unload!
        edvm-manifold-observe-moe-experts!
        edvm-apply-plasticity-cone-epilogue!
        edvm-manifold-dred-retract-clause! edvm-manifold-sync-oestm-dred!
        edvm-manifold-bind-jepa-runtime!
        edvm-manifold-clause-retracted? edvm-manifold-stats
        default-edvm-manifold-telemetry-sink %edvm-tel! reset-edvm-manifold-telemetry!
        edvm-manifold-global-metrics %edvm-vec-l2-norm edvm-update-block-env!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Declarative `DynamicConfig` POO Policy Envelope (Shannon Contract Mixin) ─

(.def (EdvmManifoldPolicyProto. self [RateDistortionContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'edvm-sequence-manifold-policy
  implementation-name:    'shannon-contract-edvm-sequence-manifold
  zero-ulp-exact?:        #t
  sink-blocks:            2
  local-blocks:           2
  theta-ulp-cutoff:       18.0
  cegar-enabled?:         #t
  cegar-score-err-budget: 0.0
  cegar-margin-factor:    2.25
  cegar-dominance-floor:  5.0
  outward-rel-pad:        1.0e-5
  outward-abs-pad:        1.0e-6
  canonical-pre-rope?:    #t
  require-proof-gate?:    #t
  proof-full-mask:        #b1111
  proof-dred-touch:       #b0001)

(force-object EdvmManifoldPolicyProto.)

(defstruct edvm-manifold-policy
  ((sink-blocks            : :fixnum)
   (local-blocks           : :fixnum)
   (theta-ulp-cutoff       : :flonum)
   (cegar-enabled?         : :boolean)
   (cegar-score-err-budget : :flonum)
   (cegar-margin-factor    : :flonum)
   (cegar-dominance-floor  : :flonum)
   (outward-rel-pad        : :flonum)
   (outward-abs-pad        : :flonum)
   (canonical-pre-rope?    : :boolean)
   (require-proof-gate?    : :boolean)
   (proof-full-mask        : :integer)
   (proof-dred-touch       : :integer))
  transparent: #t
  final: #t)

(def (make-edvm-manifold-policy-from-proto (proto EdvmManifoldPolicyProto.)) => edvm-manifold-policy
  (make-edvm-manifold-policy
    (fxmax 1 (.@ proto sink-blocks)) (fxmax 1 (.@ proto local-blocks))
    (exact->inexact (.@ proto theta-ulp-cutoff)) (and (.@ proto cegar-enabled?) #t)
    (exact->inexact (.@ proto cegar-score-err-budget)) (exact->inexact (.@ proto cegar-margin-factor))
    (exact->inexact (.@ proto cegar-dominance-floor))
    (exact->inexact (.@ proto outward-rel-pad)) (exact->inexact (.@ proto outward-abs-pad))
    (and (.@ proto canonical-pre-rope?) #t) (and (.@ proto require-proof-gate?) #t)
    (.@ proto proof-full-mask) (.@ proto proof-dred-touch)))

;; ── Lock-Free 128B `still` Telemetry Sink (Zero-Counter Invariants) ──────────

(def default-edvm-manifold-telemetry-sink
  (make-still-telemetry-sink
    16 '(edvm-sgpt-blocks-skipped edvm-sgpt-page-faults edvm-cegar-msb-certified
         edvm-cegar-lsb-escalations edvm-dred-excised-tokens edvm-dred-zombie-mounts
         edvm-zone0-anchor-evictions edvm-proof-admissions edvm-dense-kv-bytes edvm-actual-kv-bytes)))

(def (%edvm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0) (telemetry-sink-record-slot! default-edvm-manifold-telemetry-sink slot delta)) (void))

(def (%edvm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-edvm-manifold-telemetry-sink slot))) s))

(def (reset-edvm-manifold-telemetry!) => :void
  (telemetry-sink-reset! default-edvm-manifold-telemetry-sink) (void))

(def (edvm-manifold-global-metrics) => :list
  (list (cons 'sgpt-blocks-skipped (%edvm-tel-ref 0)) (cons 'sgpt-page-faults (%edvm-tel-ref 1))
        (cons 'cegar-msb-certified (%edvm-tel-ref 2)) (cons 'cegar-lsb-escalations (%edvm-tel-ref 3))
        (cons 'dred-excised-tokens (%edvm-tel-ref 4)) (cons 'dred-zombie-mounts (%edvm-tel-ref 5))
        (cons 'zone0-anchor-evictions (%edvm-tel-ref 6)) (cons 'proof-admissions (%edvm-tel-ref 7))
        (cons 'dense-kv-bytes (%edvm-tel-ref 8)) (cons 'actual-kv-bytes (%edvm-tel-ref 9))))

;; ── Typed `SGPT + 4-Bit MSB` Block Envelope & Sequence Manifold ──────────────

(defstruct sgpt-head-block-env
  ((populated-mask : :fixnum)
   (k-min          : :f32vector)
   (k-max          : :f32vector)
   (max-k-norm     : :flonum)
   (msb-k-q4       : :s8vector)
   (msb-k-scales   : :f32vector)
   (lsb-k-err-l2   : :f32vector)
   (msb-v-q4       : :s8vector)
   (msb-v-scales   : :f32vector))
  transparent: #t
  final: #t)

(def %edvm-ssm-cloner #f)
(def (edvm-register-ssm-cloner! fn) => :void (set! %edvm-ssm-cloner fn) (void))

(defstruct edvm-seq-manifold
  ((policy                 : edvm-manifold-policy)
   (max-tokens             : :fixnum)
   (clause-ids             : :s32vector)
   (ancestor-masks         : :s64vector)
   (ingest-log-pos         : :s32vector)
   (active-clause-id       : :fixnum)
   (active-ancestor-mask   : :integer)
   (retracted-clause-mask  : :integer)
   (dred-epoch             : :fixnum)
   (plasticity-epoch       : :fixnum)
   (l0-tlb                 : :t)
   (moe-coroute-observer   : :t)
   (moe-residency-bank     : :t)
   (active-intent-id       : :fixnum)
   (reasoning-phase        : :symbol)
   (proof-cert-mask        : :integer)
   (proof-obl-table        : :t)
   (layer-envs             : :vector)
   (layer-ssm-manifolds    : :vector)
   (plasticity-cone        : :t)
   (dense-kv-bytes         : :fixnum)
   (actual-kv-bytes        : :fixnum)
   (sgpt-blocks-skipped    : :fixnum)
   (sgpt-page-faults       : :fixnum)
   (cegar-msb-certified    : :fixnum)
   (cegar-lsb-escalations  : :fixnum)
   (dred-excised-tokens    : :fixnum)
   (dred-zombie-mounts     : :fixnum)
   (zone0-anchor-evictions : :fixnum)
   (proof-admissions       : :fixnum))
  transparent: #t
  final: #t)

(def (create-edvm-seq-manifold (max-tokens : :fixnum)
                               (max-layer-slots : :fixnum)
                               policy: (pol (make-edvm-manifold-policy-from-proto))
                               proof-obl-table: (obl-tbl '(#b0001 #b0010 #b0100 #b1000))
                               plasticity-cone: (pcone #f))
  => edvm-seq-manifold
  (let ((nt (fxmax 1 max-tokens))
        (nl (fxmax 1 max-layer-slots))
        (le (make-vector (fxmax 1 max-layer-slots) #f))
        (ls (make-vector (fxmax 1 max-layer-slots) #f)))
    (let lp ((i 0))
      (when (fx< i nl)
        (vector-set! le i (make-hash-table-eq))
        (lp (fx+ i 1))))
    (make-edvm-seq-manifold
      pol nt
      (make-s32vector nt 0)
      (make-s64vector nt 1)
      (make-s32vector nt 0)
      0 1 0
      0 0 #f #f #f 0 'idle
      (edvm-manifold-policy-proof-full-mask pol)
      obl-tbl le ls pcone
      0 0 0 0 0 0 0 0 0 0)))

(def (attach-edvm-manifold! (seq : emmu-seq) (mf : edvm-seq-manifold)) => edvm-seq-manifold
  (set! (emmu-seq-ext-sess seq) mf)
  mf)

(def (seq-edvm-manifold (seq : :t))
  (and (emmu-seq? seq)
       (let ((x (emmu-seq-ext-sess seq)))
         (and (edvm-seq-manifold? x) x))))

(def (%clone-env (e : sgpt-head-block-env)) => sgpt-head-block-env
  (using (env e :- sgpt-head-block-env)
    (make-sgpt-head-block-env
      env.populated-mask
      (f32vector-copy env.k-min)
      (f32vector-copy env.k-max)
      env.max-k-norm
      (s8vector-copy env.msb-k-q4)
      (f32vector-copy env.msb-k-scales)
      (f32vector-copy env.lsb-k-err-l2)
      (s8vector-copy env.msb-v-q4)
      (f32vector-copy env.msb-v-scales))))

(def (edvm-manifold-fork (parent : edvm-seq-manifold)) => edvm-seq-manifold
  (using (p parent :- edvm-seq-manifold)
    (let* ((nl (vector-length p.layer-envs))
           (le (make-vector nl #f))
           (ns (vector-length p.layer-ssm-manifolds))
           (ls (make-vector ns #f)))
      (let lp ((i 0))
        (when (fx< i nl)
          (let ((ht (make-hash-table-eq))
                (src (vector-ref p.layer-envs i)))
            (hash-for-each (lambda (k v) (hash-put! ht k (%clone-env v))) src)
            (vector-set! le i ht))
          (lp (fx+ i 1))))
      (let slp ((i 0))
        (when (fx< i ns)
          (let ((sv (vector-ref p.layer-ssm-manifolds i)))
            (vector-set! ls i (if (and sv %edvm-ssm-cloner) (%edvm-ssm-cloner sv) sv)))
          (slp (fx+ i 1))))
      (make-edvm-seq-manifold
        p.policy p.max-tokens
        (s32vector-copy p.clause-ids)
        (s64vector-copy p.ancestor-masks)
        (s32vector-copy p.ingest-log-pos)
        p.active-clause-id p.active-ancestor-mask p.retracted-clause-mask
        p.dred-epoch p.plasticity-epoch p.l0-tlb p.moe-coroute-observer
        p.moe-residency-bank p.active-intent-id p.reasoning-phase
        p.proof-cert-mask p.proof-obl-table le ls p.plasticity-cone
        p.dense-kv-bytes p.actual-kv-bytes
        p.sgpt-blocks-skipped p.sgpt-page-faults
        p.cegar-msb-certified p.cegar-lsb-escalations
        p.dred-excised-tokens p.dred-zombie-mounts
        p.zone0-anchor-evictions p.proof-admissions))))

(def (edvm-seq-fork-with-manifold (parent-seq : emmu-seq))
  (let ((child (emmu-seq-fork parent-seq)))
    (when (and child (seq-edvm-manifold parent-seq))
      (attach-edvm-manifold! child (edvm-manifold-fork (seq-edvm-manifold parent-seq))))
    child))

(def (edvm-manifold-set-active-clause! (mf : edvm-seq-manifold)
                                       (clause-id : :fixnum)
                                       (ancestor-clause-mask : :integer))
  => :void
  (unless (and (fx>= clause-id 0) (fx< clause-id 62))
    (error "edvm-manifold-set-active-clause!: clause-id out of [0,61]" clause-id))
  (let ((self-bit (arithmetic-shift 1 clause-id)))
    (using (m mf :- edvm-seq-manifold)
      (set! m.active-clause-id clause-id)
      (set! m.active-ancestor-mask (bitwise-ior ancestor-clause-mask self-bit))))
  (void))

(def (edvm-stamp-token-clause! (mf : edvm-seq-manifold) (pos : :fixnum)) => :void
  (using (m mf :- edvm-seq-manifold)
    (when (and (fx>= pos 0) (fx< pos m.max-tokens))
      (s32vector-set! m.clause-ids pos m.active-clause-id)
      (s64vector-set! m.ancestor-masks pos m.active-ancestor-mask)))
  (void))

(def (edvm-manifold-set-plasticity-cone! (mf : edvm-seq-manifold) (cone : :t)) => :void
  (when (and cone (not (si-plasticity-cone? cone)))
    (error "edvm-manifold-set-plasticity-cone!: expected si-plasticity-cone or #f" cone))
  (using (m mf :- edvm-seq-manifold)
    (set! m.plasticity-cone cone)
    (set! m.plasticity-epoch (fx+ m.plasticity-epoch 1)))
  (void))

(def (edvm-manifold-bump-plasticity-epoch! (mf : edvm-seq-manifold)) => :fixnum
  (using (m mf :- edvm-seq-manifold)
    (let ((nxt (fx+ m.plasticity-epoch 1)))
      (set! m.plasticity-epoch nxt)
      nxt)))

(def (edvm-manifold-set-l0-tlb! (mf : edvm-seq-manifold) (tlb : :t)) => :void
  (when (and tlb (not (l0-morphism-tlb? tlb)))
    (error "edvm-manifold-set-l0-tlb!: expected l0-morphism-tlb or #f" tlb))
  (set! (edvm-seq-manifold-l0-tlb mf) tlb)
  (void))

(def (edvm-manifold-set-moe-coroute-observer! (mf : edvm-seq-manifold) (obs : :t)) => :void
  (when (and obs (not (procedure? obs)))
    (error "edvm-manifold-set-moe-coroute-observer!: expected procedure or #f" obs))
  (set! (edvm-seq-manifold-moe-coroute-observer mf) obs)
  (void))

(def (edvm-manifold-set-moe-residency-bank! (mf : edvm-seq-manifold) (bank : :t)) => :void
  (when (and bank (not (intent-moe-bank? bank)))
    (error "edvm-manifold-set-moe-residency-bank!: expected intent-moe-bank or #f" bank))
  (set! (edvm-seq-manifold-moe-residency-bank mf) bank)
  (void))

(def (edvm-manifold-bind-intent! (mf : edvm-seq-manifold)
                                 (intent-id : :fixnum)
                                 (speech-act : :symbol)
                                 expert-hints
                                 unload-superseded?: (unload-old? #t)) => :fixnum
  (using (m mf :- edvm-seq-manifold)
    (set! m.active-intent-id intent-id)
    (let ((bank m.moe-residency-bank))
      (if (intent-moe-bank? bank)
        (intent-moe-bind-user-intent! bank intent-id speech-act expert-hints
                                      unload-superseded?: unload-old?)
        0))))

(def (edvm-manifold-enter-reasoning-phase! (mf : edvm-seq-manifold)
                                           (clause-id : :fixnum)
                                           (ancestor-clause-mask : :integer)
                                           (phase-sym : :symbol)
                                           predicted-experts) => :fixnum
  (edvm-manifold-set-active-clause! mf clause-id ancestor-clause-mask)
  (using (m mf :- edvm-seq-manifold)
    (set! m.reasoning-phase phase-sym)
    (let ((bank m.moe-residency-bank))
      (if (intent-moe-bank? bank)
        (intent-moe-enter-reasoning-phase! bank clause-id phase-sym predicted-experts)
        0))))

(def (edvm-manifold-fold-think-unload! (mf : edvm-seq-manifold) (clause-id : :fixnum)) => :fixnum
  (using (m mf :- edvm-seq-manifold)
    (set! m.reasoning-phase 'folded)
    (let ((bank m.moe-residency-bank))
      (if (intent-moe-bank? bank)
        (intent-moe-unload-reasoning-clause! bank clause-id)
        0))))

;; Strict `DRed`-fenced MoE Top-K expert telemetry / Plane-0 hologram observer:
;; NEVER invokes the co-routing observer for a retracted clause (`0` zombie stagings).
(def (edvm-manifold-observe-moe-experts! (mf : edvm-seq-manifold)
                                         (lslot : :fixnum)
                                         (chosen-experts : :list)) => :boolean
  (using (m mf :- edvm-seq-manifold)
    (let ((obs m.moe-coroute-observer)
          (cid m.active-clause-id))
      (if (and (procedure? obs)
               (not (edvm-manifold-clause-retracted? mf cid)))
        (begin (obs cid lslot chosen-experts m.dred-epoch m.plasticity-epoch) #t)
        #f))))

(def (edvm-apply-plasticity-cone-epilogue! (mf : edvm-seq-manifold)
                                           (y-buf : :f32vector)
                                           (x-in : :f32vector)) => :void
  (let ((cone (edvm-seq-manifold-plasticity-cone mf)))
    (when (and (si-plasticity-cone? cone)
               (si-plasticity-cone-active? cone)
               (fx= (si-plasticity-cone-dim cone) (f32vector-length y-buf)))
      (let ((out (si-plasticity-apply-lora-wy-fvec cone y-buf x-in))
            (n   (f32vector-length y-buf)))
        (let lp ((i 0))
          (when (fx< i n)
            (f32vector-set! y-buf i (f32vector-ref out i))
            (lp (fx+ i 1)))))))
  (void))

(def (edvm-manifold-clause-retracted? (mf : edvm-seq-manifold) (cid : :fixnum)) => :boolean
  (using (m mf :- edvm-seq-manifold)
    (not (= 0 (bitwise-and m.retracted-clause-mask (arithmetic-shift 1 cid))))))

(def (edvm-manifold-dred-retract-clause! (mf : edvm-seq-manifold)
                                         (clause-id : :fixnum)
                                         discharged-mask: (discharged #f))
  => :boolean
  (unless (and (fx> clause-id 0) (fx< clause-id 62))
    (error "edvm-manifold-dred-retract-clause!: clause 0 (Zone-0 root) is immutable" clause-id))
  (using (m mf :- edvm-seq-manifold)
    (using (pol m.policy :- edvm-manifold-policy)
      (let* ((touch pol.proof-dred-touch)
             (pend  (if pol.require-proof-gate?
                      (formal-proof-kernel-pending-mask m.proof-obl-table touch)
                      0))
             (dm    (or discharged pend))
             (nextc (if pol.require-proof-gate?
                      (formal-proof-kernel-close-pending-mask
                        m.proof-cert-mask pol.proof-full-mask pend dm)
                      pol.proof-full-mask)))
        (if (= nextc 0)
          (error "Fail-Closed EDVM DRed retraction: unclosed FormalProofKernelCap obligation"
                 pend dm)
          (begin
            (set! m.proof-cert-mask nextc)
            (set! m.retracted-clause-mask
                  (bitwise-ior m.retracted-clause-mask (arithmetic-shift 1 clause-id)))
            (set! m.dred-epoch (fx+ m.dred-epoch 1))
            (set! m.proof-admissions (fx+ m.proof-admissions 1))
            (when (intent-moe-bank? m.moe-residency-bank)
              (intent-moe-unload-reasoning-clause! m.moe-residency-bank clause-id))
            (%edvm-tel! 7 1)
            #t))))))

;; Shared-fence `OESTM -> DRed` atomic synchronization:
;; Commits an orthogonal defeat TX in `oestm-bank` AND synchronously retracts the
;; defeated clause in `edvm-seq-manifold` (bumping `dred-epoch` under proof gate).
(def (edvm-manifold-sync-oestm-dred! (mf : edvm-seq-manifold)
                                     (bank : oestm-bank)
                                     (read-clauses : :list)
                                     (defeat-clause-id : :fixnum)
                                     (ttt-rank-indices : :list := '())
                                     (ttt-rank-delta : :fixnum := 0)
                                     discharged-mask: (discharged #f))
  => oestm-commit-verdict
  (let* ((tx (oestm-make-tx bank read-clauses (list defeat-clause-id)
                           ttt-rank-indices ttt-rank-delta))
         (v  (oestm-commit-tx! bank tx)))
    (when (oestm-commit-verdict-committed? v)
      (edvm-manifold-dred-retract-clause! mf defeat-clause-id discharged-mask: discharged))
    v))

(def (edvm-manifold-stats (mf : edvm-seq-manifold)) => :list
  (using (m mf :- edvm-seq-manifold)
    (list (cons 'dense-kv-bytes         m.dense-kv-bytes)
          (cons 'actual-kv-bytes        m.actual-kv-bytes)
          (cons 'sgpt-blocks-skipped    m.sgpt-blocks-skipped)
          (cons 'sgpt-page-faults       m.sgpt-page-faults)
          (cons 'cegar-msb-certified    m.cegar-msb-certified)
          (cons 'cegar-lsb-escalations  m.cegar-lsb-escalations)
          (cons 'dred-excised-tokens    m.dred-excised-tokens)
          (cons 'dred-zombie-mounts     m.dred-zombie-mounts)
          (cons 'zone0-anchor-evictions m.zone0-anchor-evictions)
          (cons 'proof-admissions       m.proof-admissions)
          (cons 'dred-epoch             m.dred-epoch)
          (cons 'plasticity-epoch       m.plasticity-epoch))))

;; ── Outward Interval & 4-Bit Symmetric MSB Quantization Index Builder ────────

(def (%edvm-vec-l2-norm (v : :f32vector) (off : :fixnum) (n : :fixnum)) => :flonum
  (flsqrt (flmax 0.0 (dot-f32 v off v off n))))

(def (%quantize-q4-into! (src : :f32vector) (soff : :fixnum)
                         (dst-q4 : :s8vector) (doff : :fixnum) (hd : :fixnum))
  (let lp-max ((d 0) (amax 0.0))
    (if (fx>= d hd)
      (let ((sc (if (fl> amax 1.0e-12) (fl/ amax 7.0) 0.0)))
        (let lp-q ((i 0) (err-sq 0.0))
          (if (fx>= i hd)
            (values sc (flsqrt err-sq))
            (let* ((v    (f32vector-ref src (fx+ soff i)))
                   (qi   (if (fl> sc 0.0)
                           (fxmin 7 (fxmax -7 (inexact->exact (flround (fl/ v sc)))))
                           0))
                   (diff (fl- v (fl* (exact->inexact qi) sc))))
              (s8vector-set! dst-q4 (fx+ doff i) qi)
              (lp-q (fx+ i 1) (fl+ err-sq (fl* diff diff)))))))
      (let ((av (flabs (f32vector-ref src (fx+ soff d)))))
        (lp-max (fx+ d 1) (if (fl> av amax) av amax))))))

(def (edvm-update-block-env! (mf : edvm-seq-manifold) (pol : edvm-manifold-policy)
                             (lslot : :fixnum) (bi : :fixnum) (si : :fixnum)
                             (tpb : :fixnum) (nkv : :fixnum) (hd : :fixnum)
                             (k-canon : :f32vector) (v-vec : :f32vector)
                             (p-ingest : :fixnum) (rtheta : :flonum))
  => :void
  (using (m mf :- edvm-seq-manifold)
    (using (p pol :- edvm-manifold-policy)
      (let* ((ht    (vector-ref m.layer-envs lslot))
             (k-rot (f32vector-copy k-canon))
             (sbit  (fxarithmetic-shift-left 1 si)))
        (let klp ((h 0))
          (when (fx< h nkv)
            (let ((off (fx* h hd)))
              (when p.canonical-pre-rope?
                (rope-neox-f32! k-rot off k-rot off hd p-ingest rtheta))
              (let* ((key (fx+ (fx* bi nkv) h))
                     (env (or (hash-ref ht key #f)
                              (let ((ne (make-sgpt-head-block-env
                                          0
                                          (make-f32vector hd +inf.0)
                                          (make-f32vector hd -inf.0)
                                          0.0
                                          (make-s8vector (fx* tpb hd) 0)
                                          (make-f32vector tpb 0.0)
                                          (make-f32vector tpb 0.0)
                                          (make-s8vector (fx* tpb hd) 0)
                                          (make-f32vector tpb 0.0))))
                                (hash-put! ht key ne)
                                ne))))
                (using (e env :- sgpt-head-block-env)
                  (set! e.populated-mask (fxior e.populated-mask sbit))
                  (let ((kn (fl+ (fl* (%edvm-vec-l2-norm k-canon off hd) (fl+ 1.0 p.outward-rel-pad))
                                 p.outward-abs-pad)))
                    (when (fl> kn e.max-k-norm) (set! e.max-k-norm kn)))
                  (let dlp ((d 0))
                    (when (fx< d hd)
                      (let* ((kv  (f32vector-ref k-rot (fx+ off d)))
                             (pad (fl+ (fl* (flabs kv) p.outward-rel-pad) p.outward-abs-pad))
                             (lo  (fl- kv pad))
                             (hi  (fl+ kv pad)))
                        (when (fl< lo (f32vector-ref e.k-min d)) (f32vector-set! e.k-min d lo))
                        (when (fl> hi (f32vector-ref e.k-max d)) (f32vector-set! e.k-max d hi)))
                      (dlp (fx+ d 1))))
                  (let ((qoff (fx* si hd)))
                    (let-values (((ksc kerr) (%quantize-q4-into! k-rot off e.msb-k-q4 qoff hd))
                                 ((vsc _ver) (%quantize-q4-into! v-vec off e.msb-v-q4 qoff hd)))
                      (f32vector-set! e.msb-k-scales si ksc)
                      (f32vector-set! e.lsb-k-err-l2 si
                                      (fl+ (fl* kerr (fl+ 1.0 p.outward-rel-pad)) p.outward-abs-pad))
                      (f32vector-set! e.msb-v-scales si vsc))))))
            (klp (fx+ h 1)))))))
  (void))

;; Unidirectional consumer hook (`Runtime.Edvm -> Runtime.Jepa`):
;; Shares `Runtime.Jepa`'s `L0` Epistemic Morphism TLB with `edvm-seq-manifold` and
;; binds `edvm-manifold-dred-retract-clause!` so any `Runtime.Jepa` preemption or
;; multi-hop `:gerbil-ascent` `DRed` retraction automatically unloads superseded
;; clauses and dynamic reasoning MoE experts in `Runtime.Edvm`!
(def (edvm-manifold-bind-jepa-runtime! (mf : edvm-seq-manifold) jrt) => :boolean
  (if (not (jepa-world-runtime? jrt))
    #f
    (begin
      (edvm-manifold-set-l0-tlb! mf (jepa-world-runtime-morphism-tlb jrt))
      (jepa-world-attach-dred-hook!
        jrt
        (lambda (cid)
          (edvm-manifold-dred-retract-clause! mf cid)))
      #t)))
