;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Declarative Model-Graph Family Prototypes & Open POO CLOS-MOP
;;; Extensible Family Catalog (`profiles/inference/model-graph-families.ss`).
;;;
;;; Single Source of Truth (SSOT) for declarative `ModelGraphContract` family
;;; prototypes (`Qwen*`, `Gemma*`) AND wait-free atomic dynamic family
;;; registration built directly on `std/contracts/capability-mop.ss`
;;; (`CapabilitySliceBase.` + `CapabilityRegistry.` + CLOS `contract-and`).
;;;
;;; Strictly ZERO `models/`, `runtime/`, `reasoning/`, or `server/` imports so
;;; `profiles/` stays cleanly closed below `models/` (`PROFILES_IMPORTS_HIGHER=0`).

(import (only-in :clan/poo/object .def .o .@ .mix object? force-object)
        (only-in :clan/poo/type define-type Record Symbol element?)
        (only-in :tao3k/kontinuum/std/contracts/capability-mop
                 CapabilitySliceContract
                 CapabilitySliceBase.
                 CapabilityRegistry.
                 current-capability-overrides
                 register-capability-slice!
                 unregister-capability-slice!
                 active-capability-slice
                 resolve-capability-slice
                 with-capability-slice)
        "./json-proto-codec.ss"
        "./model-graph-contract.ss")

(export
  ;; Built-in declarative ModelGraphContract family prototypes
  QwenBase.
  Qwen2Profile.
  Qwen3Profile.
  Qwen35Profile.
  Qwen4Profile.
  GemmaBase.
  Gemma4Profile.
  ;; Open POO CLOS-MOP Model-Graph Family Catalog (`CapabilitySliceBase.`)
  ModelGraphFamilyContract
  ModelGraphFamilyCap.
  make-model-graph-family-capability
  register-model-graph-family!
  unregister-model-graph-family!
  resolve-model-graph-family
  resolve-model-graph-family-override
  registered-model-graph-families
  with-model-graph-family)

;; ── 1. Declarative Built-In Family Prototypes (JSON + POO Inheritance) ─────

(.def (QwenBase. @ [ModelGraphBase.])
  family:           "qwen"
  embed-scale-mode: "none"
  spm-clean:        #f)

(def Qwen2Json (json-proto ModelGraphContract "./specs/model-graph-qwen2.json"))
(.def (Qwen2Profile. @ [Qwen2Json QwenBase.]))

(def Qwen3Json (json-proto ModelGraphContract "./specs/model-graph-qwen3.json"))
(.def (Qwen3Profile. @ [Qwen3Json QwenBase.]))

(def Qwen35Json (json-proto ModelGraphContract "./specs/model-graph-qwen35.json"))
(.def (Qwen35Profile. @ [Qwen35Json QwenBase.]))

(def Qwen4Json (json-proto ModelGraphContract "./specs/model-graph-qwen4.json"))
(.def (Qwen4Profile. @ [Qwen4Json QwenBase.]))

(.def (GemmaBase. @ [ModelGraphBase.])
  family:           "gemma"
  embed-scale-mode: "sqrt-h"
  tie-lm-head:      #t
  spm-clean:        #t)

(def Gemma4Json (json-proto ModelGraphContract "./specs/model-graph-gemma4.json"))
(.def (Gemma4Profile. @ [Gemma4Json GemmaBase.]))

;; ── 2. Open POO CLOS-MOP Extensible Family Registry (Wait-Free Atomic) ─────

(def +model-graph-family-slice-prefix+ "model-graph-family/")

(def (%arch->sym arch)
  => :symbol
  (:- (cond
        ((symbol? arch) arch)
        ((string? arch) (string->symbol arch))
        (else (error "model-graph-family: expected symbol or string arch" arch)))
      :symbol))

(def (%arch->slice-name (arch-sym : :symbol))
  => :symbol
  (string->symbol
    (string-append +model-graph-family-slice-prefix+
                   (symbol->string arch-sym))))

(def (%slice-name->arch-sym (slice-sym : :symbol))
  (let* ((s    (symbol->string slice-sym))
         (plen (string-length +model-graph-family-slice-prefix+)))
    (and (fx> (string-length s) plen)
         (string=? (substring s 0 plen) +model-graph-family-slice-prefix+)
         (string->symbol (substring s plen (string-length s))))))

;; Checked POO Record contract enforcing EVERY registered family slice carries
;; a valid `ModelGraphContract` prototype (verified by CLOS `contract-and`).
(define-type ModelGraphFamilyContract
  (.mix (Record arch-symbol: [Symbol]
                model-proto: [ModelGraphContract])
        CapabilitySliceContract))

(.def (ModelGraphFamilyCap. self [CapabilitySliceBase.])
  feature-name:        'declarative-model-graph-family-registry
  implementation-name: 'clos-mop-model-graph-family-slice
  slice-name:          'model-graph-family/unspecified
  provider-id:         'profiles-inference-model-graph-families
  registered?:         #f
  arch-symbol:         'unspecified
  model-proto:         ModelGraphBase.
  .contract:           ModelGraphFamilyContract)

(def (make-model-graph-family-capability arch %model-proto (%provider-id 'dynamic-model-family))
  (let ((%arch-sym (%arch->sym arch)))
    (unless (and (object? %model-proto) (element? ModelGraphContract %model-proto))
      (error "ModelGraphFamilyContract violation: invalid model-proto" %arch-sym %model-proto))
    (force-object %model-proto)
    (.mix (.o slice-name:  (%arch->slice-name %arch-sym)
              provider-id: %provider-id
              registered?: #t
              arch-symbol: %arch-sym
              model-proto: %model-proto)
          ModelGraphFamilyCap.)))

(for-each force-object
          (list QwenBase.
                Qwen2Profile.
                Qwen3Profile.
                Qwen35Profile.
                Qwen4Profile.
                GemmaBase.
                Gemma4Profile.
                ModelGraphFamilyCap.))

;; Wait-free atomic registration gated by CLOS-MOP `contract-and`
;; (`register-capability-slice!` rejects malformed prototypes fail-closed).
(def (register-model-graph-family! arch model-proto (provider-id 'dynamic-model-family))
  (let* ((arch-sym (%arch->sym arch))
         (slice    (%arch->slice-name arch-sym))
         (cap      (make-model-graph-family-capability arch-sym model-proto provider-id)))
    (register-capability-slice! slice cap)
    model-proto))

(def (unregister-model-graph-family! arch)
  (unregister-capability-slice! (%arch->slice-name (%arch->sym arch))))

;; Read ONLY the active dynamic scoped override (`with-model-graph-family`),
;; returning `#f` when no scoped override is bound for `arch`.
(def (resolve-model-graph-family-override arch)
  (let* ((slice (%arch->slice-name (%arch->sym arch)))
         (hit   (assq slice (current-capability-overrides)))
         (cap   (and hit (cdr hit))))
    (and cap (.@ cap registered?) (.@ cap model-proto))))

;; Resolve from scoped override first, then wait-free atomic registry snapshot;
;; fails closed to `#f` when unregistered.
(def (resolve-model-graph-family arch)
  (let ((cap (resolve-capability-slice (%arch->slice-name (%arch->sym arch)))))
    (and cap (.@ cap registered?) (.@ cap model-proto))))

;; List `(arch-sym . model-proto)` pairs currently registered in the atomic
;; `CapabilityRegistry.` snapshot (zero locks).
(def (registered-model-graph-families)
  (let ((snap ((.@ CapabilityRegistry. .snapshot))))
    (let lp ((xs snap) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((entry (car xs))
               (asym  (%slice-name->arch-sym (car entry)))
               (cap   (cdr entry)))
          (if (and asym cap (.@ cap registered?))
            (lp (cdr xs) (cons (cons asym (.@ cap model-proto)) acc))
            (lp (cdr xs) acc)))))))

;; Dynamic scoped override (`parameterize` + automatic unwind restoration;
;; CLOS `contract-and` validates `model-proto` before binding).
(def (with-model-graph-family arch model-proto thunk (provider-id 'scoped-model-family))
  (let* ((arch-sym (%arch->sym arch))
         (slice    (%arch->slice-name arch-sym))
         (cap      (make-model-graph-family-capability arch-sym model-proto provider-id)))
    (with-capability-slice slice cap thunk)))
