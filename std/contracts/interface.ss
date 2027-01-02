;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Contracts`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Contracts
        (import: "types.ss")
        (import: "objects.ss"))

(.def Contracts
  identity: 'contracts
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.poo-contracts
          kontinuum.cap.clos-contract-composition
          kontinuum.cap.reactive-slot-lenses
          kontinuum.cap.quant-physics)
  core:
  (.o admissions: (.o)
      scope-contract: StdContractsScopeType
      exports:
      (.o prototypes: (.o algorithm-engine-base: impl.AlgorithmEngineBase.
                          spinlock-memoized-mixin: impl.SpinlockMemoizedMixin.
                          contract-protocol-mixin: impl.ContractProtocolMixin.
                          reactive-config-lens-mixin: impl.ReactiveConfigLensMixin.
                          protocol-bundle-registry: impl.ProtocolBundleRegistry.
                          serving-regime-base: impl.ServingRegimeBase.
                          epistemic-serving-regime: impl.EpistemicServingRegime.
                          cold-novelty-serving-regime: impl.ColdNoveltyServingRegime.
                          recurrent-barrier-serving-regime: impl.RecurrentBarrierServingRegime.)
          types: (.o positive-int: impl.PositiveInt
                     non-negative-int: impl.NonNegativeInt
                     positive-real: impl.PositiveReal
                     non-negative-real: impl.NonNegativeReal
                     unit-interval-real: impl.UnitIntervalReal
                     quant-dtype-symbol: impl.QuantDtypeSymbol
                     accumulator-precision-symbol: impl.AccumulatorPrecisionSymbol
                     algorithm-contract: impl.AlgorithmContract
                     engine-protocol-contract: impl.EngineProtocolContract
                     still-slab-schema-contract: impl.StillSlabSchemaContract)
          protocols: (.o std-contract-protocol: impl.+std-contract-protocol+
                         engine-contract-admissible?: impl.engine-contract-admissible?
                         engine-capabilities: impl.engine-capabilities
                         engine-diagnostics: impl.engine-diagnostics
                         engine-execute: impl.engine-execute
                         engine-specialize: impl.engine-specialize
                         engine-extension-tags: impl.engine-extension-tags
                         activate-contract-bundle-once!: impl.activate-contract-bundle-once!
                         contract-bundle-activated?: impl.contract-bundle-activated?)
          lenses: (.o trace-slot-dependencies: impl.trace-slot-dependencies
                      derive-prototype-with-lens: impl.derive-prototype-with-lens
                      derive-prototype-with-slots: impl.derive-prototype-with-slots
                      causal-cone-affected?: impl.causal-cone-affected?)
          make-feature-scope-contract: impl.make-feature-scope-contract
          ggml-wire-dtype->symbol: impl.ggml-wire-dtype->symbol
          symbol->ggml-wire-dtype: impl.symbol->ggml-wire-dtype
          quant-dtype-block-spec: impl.quant-dtype-block-spec
          quant-dtype-bytes-per-weight: impl.quant-dtype-bytes-per-weight))
  features: (.o))
