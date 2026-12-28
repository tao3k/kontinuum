;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/manifold-state
;;; Feature:   Beyond-Transformer EDVM Sequence Manifold State, COW Forking & Proof-Gated DRed
;;;
;;; Pure typed sequence manifold lifecycle (< 400 LOC), composing `./manifold-block-envelope.ss`
;;; (`EdvmManifoldPolicyProto.`, `sgpt-head-block-env`, outward interval + 4-bit MSB indexer)
;;; and re-exporting all block-envelope symbols for `100%` downstream compatibility.

(import (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone? si-plasticity-cone-active?
                 si-plasticity-cone-dim si-plasticity-apply-lora-wy-fvec
                 l0-morphism-tlb?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        "./manifold-block-envelope.ss"
        (only-in "./oestm-single-flight.ss"
                 oestm-bank oestm-commit-verdict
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

(export (import: "./manifold-block-envelope.ss")
        (struct-out edvm-seq-manifold)
        create-edvm-seq-manifold attach-edvm-manifold! seq-edvm-manifold
        edvm-register-ssm-cloner! edvm-manifold-fork edvm-seq-fork-with-manifold
        edvm-manifold-sync-parent-layer!
        edvm-manifold-set-active-clause! edvm-stamp-token-clause!
        edvm-manifold-set-force-exact-precision!
        edvm-manifold-set-plasticity-cone! edvm-manifold-bump-plasticity-epoch!
        edvm-manifold-set-l0-tlb! edvm-manifold-set-moe-coroute-observer!
        edvm-manifold-set-moe-residency-bank! edvm-manifold-bind-intent!
        edvm-manifold-enter-reasoning-phase! edvm-manifold-fold-think-unload!
        edvm-manifold-observe-moe-experts!
        edvm-apply-plasticity-cone-epilogue!
        edvm-manifold-dred-retract-clause! edvm-manifold-sync-oestm-dred!
        edvm-manifold-bind-jepa-runtime!
        edvm-manifold-clause-retracted? edvm-manifold-stats
        edvm-update-block-env!)

(declare (block) (standard-bindings) (extended-bindings))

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
   (force-exact-precision? : :boolean)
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
      (make-s32vector nt 0) (make-s64vector nt 1) (make-s32vector nt 0)
      0 1 0 0 0 #f #f #f 0 'idle #f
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
            (hash-for-each (lambda (k v) (hash-put! ht k (%clone-sgpt-head-block-env v))) src)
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
        p.moe-residency-bank p.active-intent-id p.reasoning-phase p.force-exact-precision?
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

(def (edvm-manifold-sync-parent-layer! (parent-mf : edvm-seq-manifold)
                                       (child-mf : edvm-seq-manifold)
                                       (lslot : :fixnum)
                                       (base-pos : :fixnum)
                                       (parent-pos : :fixnum)) => :void
  (using (p parent-mf :- edvm-seq-manifold)
    (using (c child-mf :- edvm-seq-manifold)
      (let ((hi (fxmin parent-pos (fx- (fxmin p.max-tokens c.max-tokens) 1))))
        (let tlp ((t (fxmax 0 base-pos)))
          (when (fx<= t hi)
            (s32vector-set! c.clause-ids t (s32vector-ref p.clause-ids t))
            (s64vector-set! c.ancestor-masks t (s64vector-ref p.ancestor-masks t))
            (s32vector-set! c.ingest-log-pos t (s32vector-ref p.ingest-log-pos t))
            (tlp (fx+ t 1)))))
      (when (and (fx>= lslot 0) (fx< lslot (vector-length p.layer-envs))
                 (fx< lslot (vector-length c.layer-envs)))
        (let ((ht (make-hash-table-eq)))
          (hash-for-each (lambda (k v) (hash-put! ht k (%clone-sgpt-head-block-env v)))
                         (vector-ref p.layer-envs lslot))
          (vector-set! c.layer-envs lslot ht)))
      (when (and (fx>= lslot 0) (fx< lslot (vector-length p.layer-ssm-manifolds))
                 (fx< lslot (vector-length c.layer-ssm-manifolds)))
        (let ((sv (vector-ref p.layer-ssm-manifolds lslot)))
          (vector-set! c.layer-ssm-manifolds lslot
                       (if (and sv %edvm-ssm-cloner) (%edvm-ssm-cloner sv) sv))))))
  (void))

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

(def (edvm-manifold-set-force-exact-precision! (mf : edvm-seq-manifold) (exact? : :boolean)) => :void
  (set! (edvm-seq-manifold-force-exact-precision? mf) (and exact? #t))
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
      (set! m.plasticity-epoch nxt) nxt)))

(def (edvm-manifold-set-l0-tlb! (mf : edvm-seq-manifold) (tlb : :t)) => :void
  (when (and tlb (not (l0-morphism-tlb? tlb)))
    (error "edvm-manifold-set-l0-tlb!: expected l0-morphism-tlb or #f" tlb))
  (set! (edvm-seq-manifold-l0-tlb mf) tlb) (void))

(def (edvm-manifold-set-moe-coroute-observer! (mf : edvm-seq-manifold) (obs : :t)) => :void
  (when (and obs (not (procedure? obs)))
    (error "edvm-manifold-set-moe-coroute-observer!: expected procedure or #f" obs))
  (set! (edvm-seq-manifold-moe-coroute-observer mf) obs) (void))

(def (edvm-manifold-set-moe-residency-bank! (mf : edvm-seq-manifold) (bank : :t)) => :void
  (when (and bank (not (intent-moe-bank? bank)))
    (error "edvm-manifold-set-moe-residency-bank!: expected intent-moe-bank or #f" bank))
  (set! (edvm-seq-manifold-moe-residency-bank mf) bank) (void))

(def (edvm-manifold-bind-intent! (mf : edvm-seq-manifold) (intent-id : :fixnum)
                                 (speech-act : :symbol) expert-hints
                                 unload-superseded?: (unload-old? #t)) => :fixnum
  (using (m mf :- edvm-seq-manifold)
    (set! m.active-intent-id intent-id)
    (if (intent-moe-bank? m.moe-residency-bank)
      (intent-moe-bind-user-intent! m.moe-residency-bank intent-id speech-act expert-hints
                                    unload-superseded?: unload-old?)
      0)))

(def (edvm-manifold-enter-reasoning-phase! (mf : edvm-seq-manifold) (clause-id : :fixnum)
                                           (ancestor-clause-mask : :integer) (phase-sym : :symbol)
                                           predicted-experts) => :fixnum
  (edvm-manifold-set-active-clause! mf clause-id ancestor-clause-mask)
  (using (m mf :- edvm-seq-manifold)
    (set! m.reasoning-phase phase-sym)
    (if (intent-moe-bank? m.moe-residency-bank)
      (intent-moe-enter-reasoning-phase! m.moe-residency-bank clause-id phase-sym predicted-experts)
      0)))

(def (edvm-manifold-fold-think-unload! (mf : edvm-seq-manifold) (clause-id : :fixnum)) => :fixnum
  (using (m mf :- edvm-seq-manifold)
    (set! m.reasoning-phase 'folded)
    (if (intent-moe-bank? m.moe-residency-bank)
      (intent-moe-unload-reasoning-clause! m.moe-residency-bank clause-id)
      0)))

(def (edvm-manifold-observe-moe-experts! (mf : edvm-seq-manifold) (lslot : :fixnum)
                                         (chosen-experts : :list)) => :boolean
  (using (m mf :- edvm-seq-manifold)
    (if (and (procedure? m.moe-coroute-observer)
             (not (edvm-manifold-clause-retracted? mf m.active-clause-id)))
      (begin (m.moe-coroute-observer m.active-clause-id lslot chosen-experts
                                     m.dred-epoch m.plasticity-epoch) #t)
      #f)))

(def (edvm-apply-plasticity-cone-epilogue! (mf : edvm-seq-manifold)
                                           (y-buf : :f32vector) (x-in : :f32vector)) => :void
  (let ((cone (edvm-seq-manifold-plasticity-cone mf)))
    (when (and (si-plasticity-cone? cone) (si-plasticity-cone-active? cone)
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

(def (edvm-manifold-dred-retract-clause! (mf : edvm-seq-manifold) (clause-id : :fixnum)
                                         discharged-mask: (discharged #f)) => :boolean
  (unless (and (fx> clause-id 0) (fx< clause-id 62))
    (error "edvm-manifold-dred-retract-clause!: clause 0 (Zone-0 root) is immutable" clause-id))
  (using (m mf :- edvm-seq-manifold)
    (using (pol m.policy :- edvm-manifold-policy)
      (let* ((touch pol.proof-dred-touch)
             (pend  (if pol.require-proof-gate?
                      (formal-proof-kernel-pending-mask m.proof-obl-table touch) 0))
             (dm    (or discharged pend))
             (nextc (if pol.require-proof-gate?
                      (formal-proof-kernel-close-pending-mask
                        m.proof-cert-mask pol.proof-full-mask pend dm)
                      pol.proof-full-mask)))
        (if (= nextc 0)
          (error "Fail-Closed EDVM DRed retraction: unclosed FormalProofKernelCap obligation" pend dm)
          (begin
            (set! m.proof-cert-mask nextc)
            (set! m.retracted-clause-mask
                  (bitwise-ior m.retracted-clause-mask (arithmetic-shift 1 clause-id)))
            (set! m.dred-epoch (fx+ m.dred-epoch 1))
            (set! m.proof-admissions (fx+ m.proof-admissions 1))
            (when (intent-moe-bank? m.moe-residency-bank)
              (intent-moe-unload-reasoning-clause! m.moe-residency-bank clause-id))
            (%edvm-tel! 7 1) #t))))))

(def (edvm-manifold-sync-oestm-dred! (mf : edvm-seq-manifold) (bank : oestm-bank)
                                     (read-clauses : :list) (defeat-clause-id : :fixnum)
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
    (list (cons 'dense-kv-bytes m.dense-kv-bytes)       (cons 'actual-kv-bytes m.actual-kv-bytes)
          (cons 'sgpt-blocks-skipped m.sgpt-blocks-skipped) (cons 'sgpt-page-faults m.sgpt-page-faults)
          (cons 'cegar-msb-certified m.cegar-msb-certified) (cons 'cegar-lsb-escalations m.cegar-lsb-escalations)
          (cons 'dred-excised-tokens m.dred-excised-tokens) (cons 'dred-zombie-mounts m.dred-zombie-mounts)
          (cons 'zone0-anchor-evictions m.zone0-anchor-evictions) (cons 'proof-admissions m.proof-admissions)
          (cons 'dred-epoch m.dred-epoch)               (cons 'plasticity-epoch m.plasticity-epoch))))

(def (edvm-update-block-env! (mf : edvm-seq-manifold) (pol : edvm-manifold-policy)
                             (lslot : :fixnum) (bi : :fixnum) (si : :fixnum)
                             (tpb : :fixnum) (nkv : :fixnum) (hd : :fixnum)
                             (k-canon : :f32vector) (v-vec : :f32vector)
                             (p-ingest : :fixnum) (rtheta : :flonum)
                             (opt-k-rot #f) (opt-acc-cell #f)) => :void
  (edvm-encode-head-block-env!
    (edvm-seq-manifold-layer-envs mf) pol lslot bi si tpb nkv hd k-canon v-vec p-ingest rtheta opt-k-rot opt-acc-cell))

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
