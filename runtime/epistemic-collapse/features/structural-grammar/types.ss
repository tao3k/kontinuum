;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract & platform-agnostic `:std/interface`
;;; protocols for `(decode +structural-grammar)`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving-layer imports, ZERO `Any`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  DecodeStructuralGrammarFeatureContract
  BpeCodecIface
  BpeCodecIface?
  BpeCodecIface-encode-text
  BpeCodecIface-decode-tokens
  AspMarlinSnapshotIface
  AspMarlinSnapshotIface?
  AspMarlinSnapshotIface-scoped-symbol-frontier
  AspMarlinSnapshotIface-current-asp-generation
  AspMarlinSnapshotIface-latest-knowledge-time
  AspMarlinSnapshotIface-world-epoch
  AspMarlinSnapshotIface-policy-epoch
  AspMarlinSnapshotIface-cone-clean?
  AspMarlinSnapshotIface-taint-clean?
  AspMarlinSnapshotIface-invalidating-events
  StructuralGrammarOracleIface
  StructuralGrammarOracleIface?
  StructuralGrammarOracleIface-probe-forced-span!
  StructuralGrammarOracleIface-probe-closed-set!
  StructuralGrammarOracleIface-advance-token!
  StructuralGrammarOracleIface-reset-oracle!)

;; Platform-agnostic exact BPE tokenizer bridge (decouples LR grammar engine
;; from any concrete tokenizer or serving backend).
(interface BpeCodecIface
  (encode-text   (text : :string))
  (decode-tokens (toks : :list)))

;; Preloaded turn-boundary immutable ASP x Marlin structural projection
;; (`0` hot-path IPC calls inside the decode loop).
(interface AspMarlinSnapshotIface
  (scoped-symbol-frontier (scope-key : :string))
  (current-asp-generation)
  (latest-knowledge-time)
  (world-epoch)
  (policy-epoch)
  (cone-clean?            (cone-id : :string))
  (taint-clean?           (cone-id : :string))
  (invalidating-events    (cone-id : :string)))

;; Runtime-owned streaming structural grammar oracle contract (adapted by
;; serving layers strictly as leaf callers; zero serving-layer dependency here).
(interface StructuralGrammarOracleIface
  (probe-forced-span! (cur-tok : :fixnum) (out-s32 : :s32vector) (cap : :fixnum))
  (probe-closed-set!  (cur-tok : :fixnum) (out-s32 : :s32vector) (cap : :fixnum))
  (advance-token!     (tok : :fixnum))
  (reset-oracle!))

(def DecodeStructuralGrammarFeatureContract
  (make-feature-scope-contract
    'decode/structural-grammar-feature
    'structural-grammar
    'decode-single-authority-structural-grammar
    'decode-gerbil-parser-lr-structural-zero-dram-engine
    required-export-slot: 'grammar-registry))
