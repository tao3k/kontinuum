;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/oopp/features/prefill/prefill
;;; Feature:   `(oopp +prefill)` — Out-of-Order Pyramidal & Chunked Prefill
;;;            Wave Scheduler Feature underneath `Runtime.oopp` (`< 400 LOC`).
;;;
;;; Exported with clean unprefixed names so downstream modules consume this
;;; feature idiomatically via `(prefix-in ... oopp-prefill.)`.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        "types.ss")

(export
  PrefillProto.
  (struct-out prefill-scheduler)
  (struct-out chunk-plan)
  make-scheduler
  plan-chunk
  slice-prompt-into-chunks
  sort-waves-out-of-order
  make-prefill-iface)

(declare (block) (standard-bindings) (extended-bindings))

(.def (PrefillProto. self [ShannonSourceChannelContractMixin.])
  feature-name:           'oopp-out-of-order-chunk-prefill
  implementation-name:    'oopp-pyramidal-zero-sync-chunk-prefill
  zero-ulp-exact?:        #t
  default-chunk-tokens:   32
  default-max-layers:     64
  min-retention-bps:      2500
  max-retention-bps:      10000)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype PrefillProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-chunk-tokens) :fixnum) 0)
           (fx<= (:- (.@ m min-retention-bps) :fixnum)
                 (:- (.@ m max-retention-bps) :fixnum))))))

(force-object PrefillProto.)

(defstruct prefill-scheduler
  ((chunk-tokens : :fixnum)
   (max-layers   : :fixnum))
  transparent: #t final: #t)

(defstruct chunk-plan
  ((wave-id                 : :fixnum)
   (phase                   : :symbol)
   (arrival-priority        : :fixnum)
   (prompt-offset           : :fixnum)
   (batch-tokens            : :fixnum)
   (chunk-tokens            : :fixnum)
   (commit-len              : :fixnum)
   (pyramidal-retention-bps : :fixnum)
   (read-only-eval?         : :boolean)
   (host-syncs              : :fixnum))
  transparent: #t final: #t)

(def (make-scheduler
       chunk-tokens: (chunk-toks : :fixnum := 32)
       max-layers:   (max-lyrs : :fixnum := 64)) => prefill-scheduler
  (make-prefill-scheduler (fxmax 1 chunk-toks) (fxmax 1 max-lyrs)))

(def (plan-chunk
       (wave-id : :fixnum) (phase : :symbol) (arrival-priority : :fixnum)
       (prompt-offset : :fixnum) (batch-tokens : :fixnum) (chunk-tokens : :fixnum)
       (commit-len : :fixnum) (retention-bps : :fixnum) (read-only? : :boolean))
  => chunk-plan
  (let ((eff-ret (fxmax 2500 (fxmin 10000 retention-bps)))
        (eff-com (if read-only? 0 (fxmax 0 (fxmin batch-tokens commit-len)))))
    (make-chunk-plan
      wave-id phase arrival-priority (fxmax 0 prompt-offset)
      (fxmax 1 batch-tokens) (fxmax 1 chunk-tokens) eff-com eff-ret read-only? 0)))

(def (slice-prompt-into-chunks
       (sched : prefill-scheduler) (total-tokens : :fixnum) (arrival-priority : :fixnum)
       retention-bps: (ret-bps : :fixnum := 10000)) => :list
  (using (s sched :- prefill-scheduler)
    (let lp ((off 0) (wid 0) (acc '()))
      (if (fx>= off total-tokens)
        (reverse acc)
        (let ((bt (fxmin s.chunk-tokens (fx- total-tokens off))))
          (lp (fx+ off bt) (fx+ wid 1)
              (cons (plan-chunk wid 'oopp-prefill arrival-priority off bt s.chunk-tokens bt ret-bps #f)
                    acc)))))))

(def (sort-waves-out-of-order (waves : :list)) => :list
  (let ins-sort ((xs waves) (acc '()))
    (if (null? xs) acc
      (ins-sort (cdr xs)
        (let ins ((item (:- (car xs) chunk-plan)) (ys acc))
          (cond
            ((null? ys) (list item))
            ((fx>= (chunk-plan-arrival-priority item)
                   (chunk-plan-arrival-priority (:- (car ys) chunk-plan)))
             (cons item ys))
            (else (cons (car ys) (ins item (cdr ys))))))))))

(defstruct prefill-feature-adapter () final: #t)
(defmethod {make-scheduler prefill-feature-adapter} (lambda (_s ct ml) (make-scheduler chunk-tokens: ct max-layers: ml)))
(defmethod {plan-chunk prefill-feature-adapter} (lambda (_s w ph pr po bt ct cl rb ro) (plan-chunk w ph pr po bt ct cl rb ro)))
(defmethod {slice-prompt-into-chunks prefill-feature-adapter} (lambda (_s sc tot pr) (slice-prompt-into-chunks sc tot pr)))
(defmethod {sort-waves-out-of-order prefill-feature-adapter} (lambda (_s ws) (sort-waves-out-of-order ws)))

(def (make-prefill-iface)
  (OoppPrefillFeatureIface (make-prefill-feature-adapter)))
