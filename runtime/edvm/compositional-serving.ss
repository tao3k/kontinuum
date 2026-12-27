;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/compositional-serving
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Pure-Scheme POO Realization of `CompositionalForwardManifoldAndServingLaw.lean` (`CFMS-1..4`)
;;; and `dev/proofs/cbmc/compositional-forward-manifold-c11/harness.c`:
;;;   1. `CFMS-1`: End-to-End Compositional `0-ULP` Forward Identity
;;;      (`L0` Morphism TLB fenced on `(spine, plasticityEpoch, dredEpoch, retractedMask, subgoal, maskHash)` ->
;;;       Epoch/Mask/Logit-Coverage-Fenced Single-Flight Coalescer with Exact-Once Linear DMA ->
;;;       Live Neural Forward Step with `0-ULP` Maxwell's Demon Vocab-Quotient LM-Head Fast Path),
;;;   2. `CFMS-2`: Shared `OESTM -> DRed -> SGPT & Plane-0 Holographic Co-Routing` Zero-Zombie Fence,
;;;   3. `CFMS-3`: Multiplicative Compound Serving Work & Zero-Copy SRFI-226 Micro-Quantum Tail-SLO Dominance,
;;;   4. `CFMS-4`: Turn-Quiescent `1/5` Selective `LeanPoo.FFI` (`closePending`) Policy Recertification.
;;;
;;; Inherits `[ShannonSourceChannelContractMixin. ConceptManifoldContractMixin. EpistemicEnvelopeContractMixin.]`
;;; directly from `Std.Contracts` via `:clan/poo` C4 MRO — zero C/FFI, zero OS mutexes, zero `Any`.

(import (only-in :clan/poo/object .def .call force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/jepa/types
        (only-in :tao3k/kontinuum/runtime/jepa/quotient-manifold
                 jepa-record-telemetry!
                 jepa-world-project-latent
                 jepa-world-energy-distance-milli)
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor)

(export
  default-compositional-serving-telemetry-sink
  reset-compositional-serving-metrics!
  compositional-serving-metrics
  EdvmCompositionalServingProto.
  (struct-out cfms-row-identity)
  (struct-out cfms-l0-entry)
  (struct-out cfms-shared-defeat-verdict)
  (struct-out cfms-batch-row)
  (struct-out cfms-jepa-batch-row)
  (struct-out cfms-row-outcome)
  (struct-out cfms-batch-receipt)
  cfms-l0-entry-admissible?
  cfms-single-flight-coalescable?
  cfms-jepa-single-flight-coalescable?
  cfms-vocab-quotient-admissible?
  cfms-evaluate-shared-defeat-fence
  cfms-serve-neural-batch!
  cfms-serve-jepa-quotient-neural-batch!
  cfms-recertify-compositional-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-compositional-serving-telemetry-sink
  (make-still-telemetry-sink
    8 '(cfms-l0-short-circuits cfms-sf-leader-waves cfms-sf-coalesced-followers
        cfms-vq-fastpath-waves cfms-dense-failclosed-waves cfms-zero-zombie-fences
        cfms-micro-quantum-yields cfms-selective-recerts)))

(def (%cfms-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-compositional-serving-telemetry-sink slot delta))
  (void))

(def (%cfms-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-compositional-serving-telemetry-sink slot))) s))

(def (reset-compositional-serving-metrics!) => :void
  (telemetry-sink-reset! default-compositional-serving-telemetry-sink) (void))

(def (compositional-serving-metrics) => :list
  (list (cons 'cfms-l0-short-circuits      (%cfms-tel-ref 0))
        (cons 'cfms-sf-leader-waves        (%cfms-tel-ref 1))
        (cons 'cfms-sf-coalesced-followers (%cfms-tel-ref 2))
        (cons 'cfms-vq-fastpath-waves      (%cfms-tel-ref 3))
        (cons 'cfms-dense-failclosed-waves (%cfms-tel-ref 4))
        (cons 'cfms-zero-zombie-fences     (%cfms-tel-ref 5))
        (cons 'cfms-micro-quantum-yields   (%cfms-tel-ref 6))
        (cons 'cfms-selective-recerts      (%cfms-tel-ref 7))))

(.def (EdvmCompositionalServingProto. self
        [ShannonSourceChannelContractMixin.
         ConceptManifoldContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'edvm-compositional-forward-manifold-and-serving
  implementation-name: 'epoch-mask-fenced-l0-single-flight-vocab-quotient-serving-pipeline)

(force-object EdvmCompositionalServingProto.)

;; ── 1. Law `CFMS-1`: Compositional `0-ULP` Row Identity & Exact Fences ───────

(defstruct cfms-row-identity
  ((spine-digest          : :fixnum)
   (plasticity-epoch      : :fixnum)
   (dred-epoch            : :fixnum)
   (retracted-clause-mask : :integer)
   (subgoal-hash          : :fixnum)
   (grammar-mask-hash     : :fixnum)
   (want-logits?          : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-row-identity)

(defstruct cfms-l0-entry
  ((identity     : cfms-row-identity)
   (cached-token : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-l0-entry)

(def (%cfms-semantic-coords-equal? (a : cfms-row-identity) (b : cfms-row-identity)) => :boolean
  (using ((x a :- cfms-row-identity) (y b :- cfms-row-identity))
    (and (fx= x.spine-digest y.spine-digest)
         (fx= x.plasticity-epoch y.plasticity-epoch)
         (fx= x.dred-epoch y.dred-epoch)
         (= x.retracted-clause-mask y.retracted-clause-mask)
         (fx= x.subgoal-hash y.subgoal-hash)
         (fx= x.grammar-mask-hash y.grammar-mask-hash))))

;; Exact `l0EntryValidForRow` (`CFMS-1`, refuting `CFMS-F1a` stale `DRed` bypass).
(def (cfms-l0-entry-admissible? (cached : cfms-row-identity) (live : cfms-row-identity)) => :boolean
  (and (%cfms-semantic-coords-equal? cached live)
       (not (cfms-row-identity-want-logits? live))))

;; Exact `singleFlightCoalescable` (`CFMS-1`, refuting `CFMS-F1b` mask/logit alias).
(def (cfms-single-flight-coalescable? (leader : cfms-row-identity)
                                      (follower : cfms-row-identity)) => :boolean
  (and (%cfms-semantic-coords-equal? leader follower)
       (or (not (cfms-row-identity-want-logits? follower))
           (cfms-row-identity-want-logits? leader))))

;; Exact `vocabQuotientFastPathAdmissible` (`CFMS-1`, refuting `CFMS-F1c` masked misuse).
(def (cfms-vocab-quotient-admissible? (row : cfms-row-identity)) => :boolean
  (using (r row :- cfms-row-identity)
    (and (not r.want-logits?)
         (fx= r.grammar-mask-hash 0))))

;; ── 2. Law `CFMS-2`: Shared `OESTM -> DRed -> SGPT & Plane-0 Co-Routing` ─────

(defstruct cfms-shared-defeat-verdict
  ((kv-admitted?            : :boolean)
   (expert-staged?          : :boolean)
   (zombie-kv-mounts        : :fixnum)
   (zombie-expert-stagings  : :fixnum)
   (base-core-evictions     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-shared-defeat-verdict)

(def (cfms-evaluate-shared-defeat-fence
       (oestm-dred-epoch : :fixnum)
       (sgpt-observed-epoch : :fixnum)
       (corouting-observed-epoch : :fixnum)
       (branch-defeated? : :boolean)
       (expert-in-base-core? : :boolean))
  => cfms-shared-defeat-verdict
  (%cfms-tel! 5)
  (let* ((sync-ok? (and (not branch-defeated?)
                        (fx= sgpt-observed-epoch oestm-dred-epoch)
                        (fx= corouting-observed-epoch oestm-dred-epoch)))
         (staged?  (and sync-ok? (not expert-in-base-core?)))
         (z-kv     (if (and branch-defeated? sync-ok?) 1 0))
         (z-exp    (if (and branch-defeated? staged?) 1 0))
         (bc-ev    (if (and expert-in-base-core? staged?) 1 0)))
    (make-cfms-shared-defeat-verdict sync-ok? staged? z-kv z-exp bc-ev)))

;; ── 3. Law `CFMS-1 + CFMS-3`: Live Neural Batch Executor & Tail Dominance ────

(defstruct cfms-batch-row
  ((agent-id      : :symbol)
   (identity      : cfms-row-identity)
   (step-thunk    : :procedure) ;; (lambda (want-logits?) -> (values tok logits lmhead-bytes kv-bytes))
   (num-layers    : :fixnum)
   (full-lm-bytes : :fixnum)
   (dense-kv-bytes : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-batch-row)

(defstruct cfms-row-outcome
  ((agent-id  : :symbol)
   (token     : :fixnum)
   (logits    : :t)
   (route-tag : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-row-outcome)

(defstruct cfms-batch-receipt
  ((outcomes                 : :list)
   (l0-hits                  : :fixnum)
   (unique-leader-waves      : :fixnum)
   (coalesced-followers      : :fixnum)
   (vq-fastpath-waves        : :fixnum)
   (dense-failclosed-waves   : :fixnum)
   (naive-layer-evals        : :fixnum)
   (composed-layer-evals     : :fixnum)
   (naive-lmhead-bytes       : :fixnum)
   (composed-lmhead-bytes    : :fixnum)
   (naive-kv-bytes           : :fixnum)
   (composed-kv-bytes        : :fixnum)
   (shannon-coding-gain      : :flonum)
   (interactive-wait-us      : :fixnum)
   (monolithic-wait-us       : :fixnum)
   (preempt-copied-bytes     : :fixnum)
   (linear-dma-double-frees  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-batch-receipt)

(def (%lookup-l0 (entries : :list) (id : cfms-row-identity))
  (let lp ((xs entries))
    (if (null? xs)
      #f
      (let ((e (:- (car xs) cfms-l0-entry)))
        (if (cfms-l0-entry-admissible? (cfms-l0-entry-identity e) id)
          e
          (lp (cdr xs)))))))

(def (%promote-leader-id (id : cfms-row-identity) (need-logits? : :boolean)) => cfms-row-identity
  (if (or (not need-logits?) (cfms-row-identity-want-logits? id))
    id
    (using (r id :- cfms-row-identity)
      (make-cfms-row-identity
        r.spine-digest r.plasticity-epoch r.dred-epoch r.retracted-clause-mask
        r.subgoal-hash r.grammar-mask-hash #t))))

(def (cfms-serve-neural-batch!
       (rows : :list)
       (l0-entries : :list)
       (dma-pool : linear-dma-staging-pool)
       (mq-cfg : micro-quantum-config)
       (hydration-src : :f32vector)
       (hydration-dst : :f32vector)
       (total-hydration-us : :fixnum))
  => cfms-batch-receipt
  (let* ((n-rows       (length rows))
         (outcomes-vec (make-vector n-rows #f))
         (df-before    (linear-dma-pool-double-frees dma-pool))
         (l0-cnt       0)
         (leaders      0)
         (followers    0)
         (vq-cnt       0)
         (dense-cnt    0)
         (naive-layers 0)
         (comp-layers  0)
         (naive-lm     0)
         (comp-lm      0)
         (naive-kv     0)
         (comp-kv      0)
         (groups       '()))
    ;; Pass 1: Tally naive dense costs, short-circuit `L0` Morphism TLB hits, and form Single-Flight groups
    (let lp ((xs rows) (idx 0))
      (unless (null? xs)
        (using (r (:- (car xs) cfms-batch-row) :- cfms-batch-row)
          (set! naive-layers (fx+ naive-layers r.num-layers))
          (set! naive-lm     (fx+ naive-lm r.full-lm-bytes))
          (set! naive-kv     (fx+ naive-kv r.dense-kv-bytes))
          (let ((l0-hit (%lookup-l0 l0-entries r.identity)))
            (if l0-hit
              (begin
                (set! l0-cnt (fx+ l0-cnt 1))
                (%cfms-tel! 0)
                (vector-set! outcomes-vec idx
                  (make-cfms-row-outcome
                    r.agent-id (cfms-l0-entry-cached-token l0-hit) #f 'l0-tlb-hit)))
              ;; Attach to existing semantic Single-Flight group (promoting leader `want-logits?` when needed)
              (let glp ((gs groups) (acc-rev '()))
                (if (null? gs)
                  (set! groups (reverse (cons (list r.identity r (list (cons idx r))) acc-rev)))
                  (let* ((g     (car gs))
                         (gid   (:- (car g) cfms-row-identity))
                         (glead (:- (cadr g) cfms-batch-row))
                         (gmems (:- (caddr g) :list)))
                    (if (%cfms-semantic-coords-equal? gid r.identity)
                      (let ((prom-id (%promote-leader-id gid (cfms-row-identity-want-logits? r.identity)))
                            (prom-row (if (cfms-row-identity-want-logits? r.identity) r glead)))
                        (set! groups
                          (append (reverse acc-rev)
                                  (cons (list prom-id prom-row (cons (cons idx r) gmems)) (cdr gs)))))
                      (glp (cdr gs) (cons g acc-rev)))))))))
        (lp (cdr xs) (fx+ idx 1))))
    ;; Pass 2: Interleave Zero-GC SRFI-226 Micro-Quantum preemption with Single-Flight leader neural execution
    (let ((mq-rcpt
            (run-preemptive-micro-quantum-schedule!
              mq-cfg hydration-src hydration-dst total-hydration-us
              (fxmax 1 (fxquotient total-hydration-us 2))
              (lambda ()
                (for-each
                  (lambda (g)
                    (let* ((gid   (:- (car g) cfms-row-identity))
                           (lrow  (:- (cadr g) cfms-batch-row))
                           (mems  (reverse (:- (caddr g) :list)))
                           (slot  (linear-dma-acquire-slot! dma-pool))
                           (want? (cfms-row-identity-want-logits? gid))
                           (vq?   (cfms-vocab-quotient-admissible? gid)))
                      (set! leaders (fx+ leaders 1))
                      (%cfms-tel! 1)
                      (if vq?
                        (begin (set! vq-cnt (fx+ vq-cnt 1)) (%cfms-tel! 3))
                        (begin (set! dense-cnt (fx+ dense-cnt 1)) (%cfms-tel! 4)))
                      (let-values (((tok logits lm-b kv-b)
                                    ((cfms-batch-row-step-thunk lrow) want?)))
                        (set! comp-layers (fx+ comp-layers (cfms-batch-row-num-layers lrow)))
                        (set! comp-lm     (fx+ comp-lm lm-b))
                        (set! comp-kv     (fx+ comp-kv kv-b))
                        (let mlp ((ms mems) (first? #t))
                          (unless (null? ms)
                            (let* ((pair (car ms))
                                   (midx (:- (car pair) :fixnum))
                                   (mrow (:- (cdr pair) cfms-batch-row))
                                   (mid  (cfms-batch-row-identity mrow)))
                              (unless first?
                                (set! followers (fx+ followers 1))
                                (%cfms-tel! 2))
                              ;; Verify `CFMS-1` Single-Flight coverage invariant on every follower
                              (unless (cfms-single-flight-coalescable? gid mid)
                                (error "cfms-serve-neural-batch!: single-flight coverage invariant violated"))
                              (vector-set! outcomes-vec midx
                                (make-cfms-row-outcome
                                  (cfms-batch-row-agent-id mrow)
                                  tok
                                  (if (cfms-row-identity-want-logits? mid) logits #f)
                                  (if first?
                                    (if vq? 'leader-vq-fastpath 'leader-dense-failclosed)
                                    'single-flight-follower))))
                            (mlp (cdr ms) #f))))
                      ;; Exact-once linear DMA slot release (`clone-fn = #f`, `0` double frees)
                      (when (fx>= slot 0)
                        (linear-dma-release-slot! dma-pool slot))))
                  groups)))))
      (%cfms-tel! 6 (micro-quantum-receipt-continuation-yields mq-rcpt))
      (let* ((naive-tot (fx+ naive-lm naive-kv))
             (comp-tot  (fx+ comp-lm comp-kv))
             (gain      (exact->inexact
                          (.call EdvmCompositionalServingProto.
                                 shannon-compression-gain
                                 (fxmax 1 naive-tot) (fxmax 1 comp-tot))))
             (df-delta  (fx- (linear-dma-pool-double-frees dma-pool) df-before)))
        (make-cfms-batch-receipt
          (vector->list outcomes-vec)
          l0-cnt leaders followers vq-cnt dense-cnt
          naive-layers comp-layers naive-lm comp-lm naive-kv comp-kv gain
          (micro-quantum-receipt-max-interactive-wait-us mq-rcpt)
          (micro-quantum-receipt-monolithic-wait-us mq-rcpt)
          (micro-quantum-receipt-preempt-copied-bytes mq-rcpt)
          df-delta)))))

;; ── 4. Law `CFMS-4`: Turn-Quiescent `1/5` `LeanPoo.FFI` Policy Hot-Swap ──────

(def (cfms-recertify-compositional-policy!
       (obl-table-handle : :t)
       (active-waves : :fixnum)
       (new-quotient-active-rows : :fixnum)
       (full-vocab-rows : :fixnum))
  (if (or (fx> active-waves 0)
          (fx<= new-quotient-active-rows 0)
          (fx>= new-quotient-active-rows full-vocab-rows))
    (values #f 0 0)
    (let* ((touch #b00001)
           (pend  (formal-proof-kernel-pending-mask obl-table-handle touch))
           (cert  (formal-proof-kernel-close-pending-mask #b11111 #b11111 pend pend)))
      (when (and (= pend #b00001) (= cert #b11111))
        (%cfms-tel! 7))
      (values (and (= pend #b00001) (= cert #b11111)) pend cert))))

;; ── 5. Unidirectional `Runtime.Edvm -> Runtime.Jepa` Quotient Batch Serving ──

(defstruct cfms-jepa-batch-row
  ((agent-id        : :symbol)
   (identity        : cfms-row-identity)
   (probe-latent    : :f32vector)
   (plasticity-cone : :t)
   (step-thunk      : :procedure)
   (num-layers      : :fixnum)
   (full-lm-bytes   : :fixnum)
   (dense-kv-bytes  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#cfms-jepa-batch-row)

(def (%cfms-non-spine-fences-equal? (a : cfms-row-identity) (b : cfms-row-identity)) => :boolean
  (using ((x a :- cfms-row-identity) (y b :- cfms-row-identity))
    (and (fx= x.plasticity-epoch y.plasticity-epoch)
         (fx= x.dred-epoch y.dred-epoch)
         (= x.retracted-clause-mask y.retracted-clause-mask)
         (fx= x.subgoal-hash y.subgoal-hash)
         (fx= x.grammar-mask-hash y.grammar-mask-hash))))

(def (cfms-jepa-single-flight-coalescable?
       (jrt : jepa-world-runtime)
       (leader : cfms-row-identity)
       (leader-z : :f32vector)
       (follower : cfms-row-identity)
       (follower-z : :f32vector)) => :boolean
  (and (%cfms-non-spine-fences-equal? leader follower)
       (or (not (cfms-row-identity-want-logits? follower))
           (cfms-row-identity-want-logits? leader))
       (or (fx= (cfms-row-identity-spine-digest leader)
                (cfms-row-identity-spine-digest follower))
           (let ((edist (jepa-world-energy-distance-milli jrt leader-z follower-z)))
             (.call (jepa-world-runtime-proto jrt) coalesce-continuations?
                    edist
                    (cfms-row-identity-retracted-clause-mask leader)
                    (cfms-row-identity-retracted-clause-mask follower)
                    (cfms-row-identity-plasticity-epoch leader)
                    (cfms-row-identity-plasticity-epoch follower)
                    (cfms-row-identity-dred-epoch leader)
                    (cfms-row-identity-dred-epoch follower))))))

(def (cfms-serve-jepa-quotient-neural-batch!
       (jrt : jepa-world-runtime)
       (rows : :list)
       (l0-entries : :list)
       (dma-pool : linear-dma-staging-pool)
       (mq-cfg : micro-quantum-config)
       (hydration-src : :f32vector)
       (hydration-dst : :f32vector)
       (total-hydration-us : :fixnum))
  => cfms-batch-receipt
  (let* ((n-rows       (length rows))
         (outcomes-vec (make-vector n-rows #f))
         (df-before    (linear-dma-pool-double-frees dma-pool))
         (l0-cnt       0)
         (leaders      0)
         (followers    0)
         (vq-cnt       0)
         (dense-cnt    0)
         (naive-layers 0)
         (comp-layers  0)
         (naive-lm     0)
         (comp-lm      0)
         (naive-kv     0)
         (comp-kv      0)
         (groups       '()))
    (let lp ((xs rows) (idx 0))
      (unless (null? xs)
        (using (r (:- (car xs) cfms-jepa-batch-row) :- cfms-jepa-batch-row)
          (set! naive-layers (fx+ naive-layers r.num-layers))
          (set! naive-lm     (fx+ naive-lm r.full-lm-bytes))
          (set! naive-kv     (fx+ naive-kv r.dense-kv-bytes))
          (let ((l0-hit (%lookup-l0 l0-entries r.identity)))
            (if l0-hit
              (begin
                (set! l0-cnt (fx+ l0-cnt 1))
                (%cfms-tel! 0)
                (vector-set! outcomes-vec idx
                  (make-cfms-row-outcome
                    r.agent-id (cfms-l0-entry-cached-token l0-hit) #f 'l0-tlb-hit)))
              (let ((rz (jepa-world-project-latent
                          jrt r.probe-latent plasticity-cone: r.plasticity-cone)))
                (let glp ((gs groups) (acc-rev '()))
                  (if (null? gs)
                    (set! groups
                      (reverse (cons (list r.identity rz r (list (list idx r rz))) acc-rev)))
                    (let* ((g     (car gs))
                           (gid   (:- (car g) cfms-row-identity))
                           (gz    (:- (cadr g) :f32vector))
                           (glead (:- (caddr g) cfms-jepa-batch-row))
                           (gmems (:- (cadddr g) :list))
                           (prom  (%promote-leader-id gid (cfms-row-identity-want-logits? r.identity))))
                      (if (cfms-jepa-single-flight-coalescable? jrt prom gz r.identity rz)
                        (let ((prom-row (if (cfms-row-identity-want-logits? r.identity) r glead)))
                          (set! groups
                            (append (reverse acc-rev)
                                    (cons (list prom gz prom-row (cons (list idx r rz) gmems))
                                          (cdr gs)))))
                        (glp (cdr gs) (cons g acc-rev))))))))))
        (lp (cdr xs) (fx+ idx 1))))
    (let ((mq-rcpt
            (run-preemptive-micro-quantum-schedule!
              mq-cfg hydration-src hydration-dst total-hydration-us
              (fxmax 1 (fxquotient total-hydration-us 2))
              (lambda ()
                (for-each
                  (lambda (g)
                    (let* ((gid   (:- (car g) cfms-row-identity))
                           (gz    (:- (cadr g) :f32vector))
                           (lrow  (:- (caddr g) cfms-jepa-batch-row))
                           (mems  (reverse (:- (cadddr g) :list)))
                           (slot  (linear-dma-acquire-slot! dma-pool))
                           (want? (cfms-row-identity-want-logits? gid))
                           (vq?   (cfms-vocab-quotient-admissible? gid)))
                      (set! leaders (fx+ leaders 1))
                      (%cfms-tel! 1)
                      (if vq?
                        (begin (set! vq-cnt (fx+ vq-cnt 1)) (%cfms-tel! 3))
                        (begin (set! dense-cnt (fx+ dense-cnt 1)) (%cfms-tel! 4)))
                      (let-values (((tok logits lm-b kv-b)
                                    ((cfms-jepa-batch-row-step-thunk lrow) want?)))
                        (set! comp-layers (fx+ comp-layers (cfms-jepa-batch-row-num-layers lrow)))
                        (set! comp-lm     (fx+ comp-lm lm-b))
                        (set! comp-kv     (fx+ comp-kv kv-b))
                        (let mlp ((ms mems) (first? #t))
                          (unless (null? ms)
                            (let* ((trip (car ms))
                                   (midx (:- (car trip) :fixnum))
                                   (mrow (:- (cadr trip) cfms-jepa-batch-row))
                                   (mz   (:- (caddr trip) :f32vector))
                                   (mid  (cfms-jepa-batch-row-identity mrow)))
                              (unless first?
                                (set! followers (fx+ followers 1))
                                (%cfms-tel! 2)
                                (jepa-record-telemetry! 0 1))
                              (unless (cfms-jepa-single-flight-coalescable? jrt gid gz mid mz)
                                (error "cfms-serve-jepa-quotient-neural-batch!: quotient coverage invariant violated"))
                              (vector-set! outcomes-vec midx
                                (make-cfms-row-outcome
                                  (cfms-jepa-batch-row-agent-id mrow)
                                  tok
                                  (if (cfms-row-identity-want-logits? mid) logits #f)
                                  (if first?
                                    (if vq? 'leader-vq-fastpath 'leader-dense-failclosed)
                                    'jepa-quotient-follower))))
                            (mlp (cdr ms) #f))))
                      (when (fx>= slot 0)
                        (linear-dma-release-slot! dma-pool slot))))
                  groups)))))
      (%cfms-tel! 6 (micro-quantum-receipt-continuation-yields mq-rcpt))
      (let* ((naive-tot (fx+ naive-lm naive-kv))
             (comp-tot  (fx+ comp-lm comp-kv))
             (gain      (exact->inexact
                          (.call EdvmCompositionalServingProto.
                                 shannon-compression-gain
                                 (fxmax 1 naive-tot) (fxmax 1 comp-tot))))
             (df-delta  (fx- (linear-dma-pool-double-frees dma-pool) df-before)))
        (make-cfms-batch-receipt
          (vector->list outcomes-vec)
          l0-cnt leaders followers vq-cnt dense-cnt
          naive-layers comp-layers naive-lm comp-lm naive-kv comp-kv gain
          (micro-quantum-receipt-max-interactive-wait-us mq-rcpt)
          (micro-quantum-receipt-monolithic-wait-us mq-rcpt)
          (micro-quantum-receipt-preempt-copied-bytes mq-rcpt)
          df-delta)))))
