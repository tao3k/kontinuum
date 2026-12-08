;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Contracts`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Contracts)

(.def Contracts
  identity: 'contracts
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.poo-contracts
          kontinuum.cap.quant-physics)
  core:
  (.o admissions: (.o)
      scope-contract: StdContractsScopeType
      exports:
      (.o prototypes: (.o algorithm-engine-base: impl.AlgorithmEngineBase.
                          spinlock-memoized-mixin: impl.SpinlockMemoizedMixin.)
          types: (.o positive-int: impl.PositiveInt
                     non-negative-int: impl.NonNegativeInt
                     positive-real: impl.PositiveReal
                     unit-interval-real: impl.UnitIntervalReal
                     quant-dtype-symbol: impl.QuantDtypeSymbol
                     accumulator-precision-symbol: impl.AccumulatorPrecisionSymbol
                     algorithm-contract: impl.AlgorithmContract)
          make-feature-scope-contract: impl.make-feature-scope-contract
          ggml-wire-dtype->symbol: impl.ggml-wire-dtype->symbol
          symbol->ggml-wire-dtype: impl.symbol->ggml-wire-dtype
          quant-dtype-block-spec: impl.quant-dtype-block-spec
          quant-dtype-bytes-per-weight: impl.quant-dtype-bytes-per-weight))
  features: (.o))
