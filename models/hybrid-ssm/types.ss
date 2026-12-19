;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for Hybrid Gated DeltaNet Linear-Attention
;;; SSM + GQA + Sparse MoE (`Models.hybrid-ssm`, ADR-0025).
;;; Strictly ZERO `Any` / `:t` types and ZERO hardcoded layer-count caps.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Or Exactly Bool String Object)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/models/spec/types)
(export (struct-out deltanet-ssm-config)
        layer-kind-sym?
        hybrid-layer-schedule-valid?
        deltanet-ssm-config-valid?
        LayerKindSymbol
        DeltanetSsmConfigType
        HybridSsmScopeType)

(def (layer-kind-sym? x) => :boolean
  (if (memq x '(gqa deltanet)) #t #f))

(def (hybrid-layer-schedule-valid? sched) => :boolean
  (if (and (string? sched)
           (fx> (string-length sched) 0)
           (let ((len (string-length sched)))
             (let lp ((i 0))
               (if (fx>= i len)
                 #t
                 (let ((ch (string-ref sched i)))
                   (if (or (char=? ch #\S) (char=? ch #\s)
                           (char=? ch #\A) (char=? ch #\a)
                           (char=? ch #\G) (char=? ch #\g))
                     (lp (fx+ i 1))
                     #f))))))
    #t
    #f))

;; Parametric Gated DeltaNet SSM geometry descriptor (arbitrary schedule & dims).
(defstruct deltanet-ssm-config
  ((ssm-n-heads     : :fixnum)
   (ssm-head-k-dim  : :fixnum)
   (ssm-head-v-dim  : :fixnum)
   (ssm-conv-kernel : :fixnum)
   (layer-schedule  : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#deltanet-ssm-config)

(def (deltanet-ssm-config-valid? x) => :boolean
  (if (and (deltanet-ssm-config? x)
           (let ((nh (deltanet-ssm-config-ssm-n-heads x))
                 (kd (deltanet-ssm-config-ssm-head-k-dim x))
                 (vd (deltanet-ssm-config-ssm-head-v-dim x))
                 (ck (deltanet-ssm-config-ssm-conv-kernel x))
                 (sc (deltanet-ssm-config-layer-schedule x)))
             (and (fixnum? nh) (fx> nh 0)
                  (fixnum? kd) (fx> kd 0)
                  (fixnum? vd) (fx> vd 0)
                  (fixnum? ck) (fx>= ck 2)
                  (hybrid-layer-schedule-valid? sc))))
    #t
    #f))

(define-type LayerKindSymbol
  (Or (Exactly 'gqa) (Exactly 'deltanet)))

(define-type (DeltanetSsmConfigType @ Type.)
  .element?: deltanet-ssm-config-valid?)

(define-type HybridSsmScopeType
  (.cc (Record GatedDeltaNetSpec.: [Object]
               HybridDeltaNetGQASpec.: [Object]
               HybridDeltaNetMoESpec.: [Object]
               valid-layer-schedule?:
                 [(.cc Function. inputs: [String] outputs: [Bool])]
               build-deltanet-ssm-config:
                 [(.cc Function.
                       inputs: [Integer Integer Integer Integer String]
                       outputs: [DeltanetSsmConfigType])]
               ssm-snapshot-bytes:
                 [(.cc Function. inputs: [DeltanetSsmConfigType] outputs: [Integer])]
               hybrid-slab-bytes:
                 [(.cc Function.
                       inputs: [DeltanetSsmConfigType Integer Integer WeightDtypeSymbol]
                       outputs: [Integer])])
       identity: 'models-hybrid-ssm/scope
       sealed: #t))

(for-each force-object
          (list LayerKindSymbol DeltanetSsmConfigType HybridSsmScopeType))
