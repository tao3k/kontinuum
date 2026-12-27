;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/compositional-serving
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Compositional Forward Manifold Serving & Unidirectional `Runtime.Edvm -> Runtime.Jepa`
;;; Quotient Batch Serving (< 400 LOC, composing `./compositional-serving-core.ss`).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/jepa/types
        (only-in :tao3k/kontinuum/runtime/jepa/quotient-manifold
                 jepa-record-telemetry!
                 jepa-world-project-latent
                 jepa-world-energy-distance-milli)
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        "./compositional-serving-core.ss")

(export
  (import: "./compositional-serving-core.ss")
  (struct-out cfms-jepa-batch-row)
  cfms-jepa-single-flight-coalescable?
  cfms-serve-jepa-quotient-neural-batch!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cfms-jepa-batch-row
  ((agent-id        : :symbol)
   (identity        : cfms-row-identity)
   (probe-latent    : :f32vector)
   (plasticity-cone : :t)
   (step-thunk      : :procedure)
   (num-layers      : :fixnum)
   (full-lm-bytes   : :fixnum)
   (dense-kv-bytes  : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#cfms-jepa-batch-row)

(def (%cfms-non-spine-fences-equal? (a : cfms-row-identity) (b : cfms-row-identity)) => :boolean
  (using ((x a :- cfms-row-identity) (y b :- cfms-row-identity))
    (and (fx= x.plasticity-epoch y.plasticity-epoch)
         (fx= x.dred-epoch y.dred-epoch)
         (= x.retracted-clause-mask y.retracted-clause-mask)
         (fx= x.subgoal-hash y.subgoal-hash)
         (fx= x.grammar-mask-hash y.grammar-mask-hash))))

(def (cfms-jepa-single-flight-coalescable?
       (jrt : jepa-world-runtime) (leader : cfms-row-identity) (leader-z : :f32vector)
       (follower : cfms-row-identity) (follower-z : :f32vector)) => :boolean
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
       (jrt : jepa-world-runtime) (rows : :list) (l0-entries : :list)
       (dma-pool : linear-dma-staging-pool) (mq-cfg : micro-quantum-config)
       (hydration-src : :f32vector) (hydration-dst : :f32vector)
       (total-hydration-us : :fixnum)) => cfms-batch-receipt
  (let* ((n-rows (length rows)) (outcomes-vec (make-vector n-rows #f))
         (df-before (linear-dma-pool-double-frees dma-pool))
         (l0-cnt 0) (leaders 0) (followers 0) (vq-cnt 0) (dense-cnt 0)
         (naive-layers 0) (comp-layers 0) (naive-lm 0) (comp-lm 0) (naive-kv 0) (comp-kv 0)
         (groups '()))
    (let lp ((xs rows) (idx 0))
      (unless (null? xs)
        (using (r (:- (car xs) cfms-jepa-batch-row) :- cfms-jepa-batch-row)
          (set! naive-layers (fx+ naive-layers r.num-layers))
          (set! naive-lm (fx+ naive-lm r.full-lm-bytes))
          (set! naive-kv (fx+ naive-kv r.dense-kv-bytes))
          (let ((l0-hit (cfms-lookup-l0 l0-entries r.identity)))
            (if l0-hit
              (begin
                (set! l0-cnt (fx+ l0-cnt 1)) (cfms-record-telemetry! 0)
                (vector-set! outcomes-vec idx
                  (make-cfms-row-outcome r.agent-id (cfms-l0-entry-cached-token l0-hit) #f 'l0-tlb-hit)))
              (let ((rz (jepa-world-project-latent jrt r.probe-latent plasticity-cone: r.plasticity-cone)))
                (let glp ((gs groups) (acc-rev '()))
                  (if (null? gs)
                    (set! groups (reverse (cons (list r.identity rz r (list (list idx r rz))) acc-rev)))
                    (let* ((g (car gs)) (gid (:- (car g) cfms-row-identity))
                           (gz (:- (cadr g) :f32vector)) (glead (:- (caddr g) cfms-jepa-batch-row))
                           (gmems (:- (cadddr g) :list))
                           (prom (cfms-promote-leader-id gid (cfms-row-identity-want-logits? r.identity))))
                      (if (cfms-jepa-single-flight-coalescable? jrt prom gz r.identity rz)
                        (let ((prom-row (if (cfms-row-identity-want-logits? r.identity) r glead)))
                          (set! groups (append (reverse acc-rev)
                                               (cons (list prom gz prom-row (cons (list idx r rz) gmems)) (cdr gs)))))
                        (glp (cdr gs) (cons g acc-rev))))))))))
        (lp (cdr xs) (fx+ idx 1))))
    (let ((mq-rcpt
            (run-preemptive-micro-quantum-schedule!
              mq-cfg hydration-src hydration-dst total-hydration-us
              (fxmax 1 (fxquotient total-hydration-us 2))
              (lambda ()
                (for-each
                  (lambda (g)
                    (let* ((gid (:- (car g) cfms-row-identity)) (gz (:- (cadr g) :f32vector))
                           (lrow (:- (caddr g) cfms-jepa-batch-row))
                           (mems (reverse (:- (cadddr g) :list)))
                           (slot (linear-dma-acquire-slot! dma-pool))
                           (want? (cfms-row-identity-want-logits? gid))
                           (vq? (cfms-vocab-quotient-admissible? gid)))
                      (set! leaders (fx+ leaders 1)) (cfms-record-telemetry! 1)
                      (if vq?
                        (begin (set! vq-cnt (fx+ vq-cnt 1)) (cfms-record-telemetry! 3))
                        (begin (set! dense-cnt (fx+ dense-cnt 1)) (cfms-record-telemetry! 4)))
                      (let-values (((tok logits lm-b kv-b) ((cfms-jepa-batch-row-step-thunk lrow) want?)))
                        (set! comp-layers (fx+ comp-layers (cfms-jepa-batch-row-num-layers lrow)))
                        (set! comp-lm (fx+ comp-lm lm-b)) (set! comp-kv (fx+ comp-kv kv-b))
                        (let mlp ((ms mems) (first? #t))
                          (unless (null? ms)
                            (let* ((trip (car ms)) (midx (:- (car trip) :fixnum))
                                   (mrow (:- (cadr trip) cfms-jepa-batch-row))
                                   (mz (:- (caddr trip) :f32vector))
                                   (mid (cfms-jepa-batch-row-identity mrow)))
                              (unless first?
                                (set! followers (fx+ followers 1))
                                (cfms-record-telemetry! 2)
                                (jepa-record-telemetry! 0 1))
                              (unless (cfms-jepa-single-flight-coalescable? jrt gid gz mid mz)
                                (error "cfms-serve-jepa-quotient-neural-batch!: quotient coverage invariant violated"))
                              (vector-set! outcomes-vec midx
                                (make-cfms-row-outcome
                                  (cfms-jepa-batch-row-agent-id mrow) tok
                                  (if (cfms-row-identity-want-logits? mid) logits #f)
                                  (if first?
                                    (if vq? 'leader-vq-fastpath 'leader-dense-failclosed)
                                    'jepa-quotient-follower))))
                            (mlp (cdr ms) #f))))
                      (when (fx>= slot 0) (linear-dma-release-slot! dma-pool slot))))
                  groups)))))
      (cfms-record-telemetry! 6 (micro-quantum-receipt-continuation-yields mq-rcpt))
      (let* ((naive-tot (fx+ naive-lm naive-kv)) (comp-tot (fx+ comp-lm comp-kv))
             (gain (exact->inexact (.call EdvmCompositionalServingProto.
                                          shannon-compression-gain (fxmax 1 naive-tot) (fxmax 1 comp-tot))))
             (df-delta (fx- (linear-dma-pool-double-frees dma-pool) df-before)))
        (make-cfms-batch-receipt
          (vector->list outcomes-vec) l0-cnt leaders followers vq-cnt dense-cnt
          naive-layers comp-layers naive-lm comp-lm naive-kv comp-kv gain
          (micro-quantum-receipt-max-interactive-wait-us mq-rcpt)
          (micro-quantum-receipt-monolithic-wait-us mq-rcpt)
          (micro-quantum-receipt-preempt-copied-bytes mq-rcpt) df-delta)))))
