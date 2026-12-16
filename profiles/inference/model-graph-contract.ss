;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative POO CLOS-MOP Contract & Base Prototype for JSON-Extensible
;;; Model Profiles (`profiles/inference/model-graph-contract.ss`).
;;;
;;; Every model family (`profiles/inference/model-graph-families.ss`, or any
;;; user-supplied JSON profile) composes over `ModelGraphBase.` via `json-proto`
;;; + POO inheritance, automatically inheriting `ContractProtocolMixin.` and
;;; participating in CLOS-MOP `contract-and` (`engine-contract-admissible?`)
;;; and `policy-append` (`engine-capabilities`, `engine-diagnostics`) on
;;; `+std-contract-protocol+`:
;;;   (def Qwen4Json (json-proto ModelGraphContract "./specs/model-graph-qwen4.json"))
;;;   (.def (Qwen4Profile. @ [Qwen4Json QwenBase.]))

(import (only-in :clan/poo/object .def .@ .mix force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Bool String List element?)
        (only-in :clan/poo/number Integer Real)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 ContractProtocolMixin.
                 engine-contract-admissible?
                 engine-contract-admissible?$clos-generic
                 engine-capabilities
                 engine-capabilities$clos-generic
                 engine-diagnostics
                 engine-diagnostics$clos-generic))

(export ModelGraphContract
        ModelGraphBase.
        model-graph-contract-admissible?)

(define-type ModelGraphContract
  (Record
    arch:             [String  default: "qwen3"]
    family:           [String  default: "qwen"]
    metadata-prefix:  [String  default: "qwen3"]
    residual-mode:    [String  default: "standard"]       ;; "standard" | "hc-4stream"
    attention-mode:   [String  default: "gqa"]            ;; "gqa" | "swa-global" | "hybrid-gdn-qsa"
    ffn-mode:         [String  default: "dense-swiglu"]   ;; "dense-swiglu" | "parallel-dense-moe-geglu" | "moe-shexp-swiglu"
    embed-scale-mode: [String  default: "none"]           ;; "none" | "sqrt-h"
    tie-lm-head:      [Bool    default: #f]
    ple-enabled:      [Bool    default: #f]
    spm-clean:        [Bool    default: #f]
    default-softcap:  [Real    default: 0.0]
    chat-template:    [String  default: "chatml"]         ;; "chatml" | "qwen4-chatml" | "gemma4-turn"
    eos-ids:          [(List Integer) default: '()]
    template-tokens:  [(List Integer) default: '()]
    hc-streams:       [Integer default: 4]
    hc-low-rank:      [Integer default: 256]
    gdn-nk:           [Integer default: 16]
    gdn-nv:           [Integer default: 32]
    gdn-dk:           [Integer default: 128]
    ple-heads:        [Integer default: 16]
    ple-head-dim:     [Integer default: 128]
    ple-dilation:     [Integer default: 3]
    ple-tensor:       [String  default: "per_layer_token_embd.weight"]))

(.def (ModelGraphBase. self [ContractProtocolMixin.])
  feature-name:        'declarative-model-graph-profile
  implementation-name: 'clos-mop-model-graph-prototype
  zero-ulp-exact?:     #t
  arch:                "qwen3"
  family:              "qwen"
  metadata-prefix:     "qwen3"
  residual-mode:       "standard"
  attention-mode:      "gqa"
  ffn-mode:            "dense-swiglu"
  embed-scale-mode:    "none"
  tie-lm-head:         #f
  ple-enabled:         #f
  spm-clean:           #f
  default-softcap:     0.0
  chat-template:       "chatml"
  eos-ids:             '()
  template-tokens:     '()
  hc-streams:          4
  hc-low-rank:         256
  gdn-nk:              16
  gdn-nv:              32
  gdn-dk:              128
  ple-heads:           16
  ple-head-dim:        128
  ple-dilation:        3
  ple-tensor:          "per_layer_token_embd.weight"
  .derive:             (lambda (overrides) (.mix overrides self)))

(def (%nonneg-int-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((ys xs))
             (or (null? ys)
                 (and (integer? (car ys))
                      (exact? (car ys))
                      (>= (car ys) 0)
                      (lp (cdr ys))))))
    #t #f))

(def (%string-member? s allowed) => :boolean
  (if (and (string? s)
           (let lp ((xs allowed))
             (and (pair? xs)
                  (or (string=? s (car xs)) (lp (cdr xs))))))
    #t #f))

(def (model-graph-contract-admissible? m) => :boolean
  (if (and (element? ModelGraphContract m)
           (fx> (string-length (.@ m arch)) 0)
           (fx> (string-length (.@ m family)) 0)
           (fx> (string-length (.@ m metadata-prefix)) 0)
           (%string-member? (.@ m residual-mode) '("standard" "hc-4stream"))
           (%string-member? (.@ m attention-mode) '("gqa" "swa-global" "hybrid-gdn-qsa"))
           (%string-member? (.@ m ffn-mode) '("dense-swiglu" "parallel-dense-moe-geglu" "moe-shexp-swiglu"))
           (%string-member? (.@ m embed-scale-mode) '("none" "sqrt-h"))
           (%string-member? (.@ m chat-template) '("chatml" "qwen4-chatml" "gemma4-turn"))
           (let ((sc (exact->inexact (.@ m default-softcap))))
             (and (finite? sc) (>= sc 0.0)))
           (%nonneg-int-list? (.@ m eos-ids))
           (%nonneg-int-list? (.@ m template-tokens))
           (> (.@ m hc-streams) 0)
           (> (.@ m hc-low-rank) 0)
           (let ((nk (.@ m gdn-nk))
                 (nv (.@ m gdn-nv))
                 (dk (.@ m gdn-dk)))
             (and (> nk 0) (> nv 0) (> dk 0) (= (modulo nv nk) 0)))
           (> (.@ m ple-heads) 0)
           (> (.@ m ple-head-dim) 0)
           (> (.@ m ple-dilation) 0)
           (or (not (.@ m ple-enabled))
               (fx> (string-length (.@ m ple-tensor)) 0)))
    #t #f))

;; Authentic CLOS-MOP methods on `+std-contract-protocol+` for all
;; `ModelGraphBase.` descendants (`contract-and` + `policy-append`).
(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype ModelGraphBase.)) _ctx)
      (qualifier (contract-and))
      (model-graph-contract-admissible? m))

    (.defmethod (engine-capabilities (m (prototype ModelGraphBase.)))
      (qualifier policy-append)
      (list (string->symbol (.@ m family))
            (string->symbol (.@ m attention-mode))
            (string->symbol (.@ m ffn-mode))))

    (.defmethod (engine-diagnostics (m (prototype ModelGraphBase.)) _ctx)
      (qualifier policy-append)
      (list (cons 'arch (.@ m arch))
            (cons 'family (.@ m family))
            (cons 'attention-mode (.@ m attention-mode))
            (cons 'ffn-mode (.@ m ffn-mode))))))

(force-object ModelGraphBase.)
