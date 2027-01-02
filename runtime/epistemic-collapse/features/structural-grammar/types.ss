;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract & platform-agnostic `:std/interface`
;;; protocols for `(decode +structural-grammar)`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving-layer imports, ZERO `Any`.

(import :std/interface
        :std/list/walist
        (only-in :clan/poo/type define-type Or Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        (only-in :tao3k/kontinuum/std/protocols/syntax defprotocol-snapshot))

(export
  DecodeStructuralGrammarFeatureContract
  OpenSpanRewindActionType
  (struct-out open-span-tail-ctx)
  make-open-span-tail-ctx/checked
  OpenSpanRunnerIface
  OpenSpanRunnerIface?
  OpenSpanRunnerIface-init-prompt!
  OpenSpanRunnerIface-pre-delta!
  OpenSpanRunnerIface-sync-mtp-delta!
  OpenSpanRunnerIface-sync-kv!
  OpenSpanRunnerIface-rewind-to!
  OpenSpanRunnerIface-run-span!
  make-closure-open-span-runner-iface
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

;; Declarative `:clan/poo/type` domain contract for Stage-C `0-ULP` boundary rewind actions (`SMH-2b`).
(define-type OpenSpanRewindActionType
  (Or (Exactly 'none)
      (Exactly 'kv-only)
      (Exactly 'recur-restore-zero)
      (Exactly 'recur-restore-replay)
      (Exactly 'fail-closed)))

;; Single-source Plane-3 `defprotocol-snapshot` for Stage-C canonical merged-delimiter
;; tail retention (`SG-9b` + `SMH-2b`): generates `defstruct ... final: #t`, automatic
;; `:json` walist method, and fail-closed `make-open-span-tail-ctx/checked` in ONE form!
(defprotocol-snapshot open-span-tail-ctx
  ((pos0       "pos0"       fixnum?)
   (pos1       "pos1"       fixnum?)
   (body-n     "body_n"     fixnum?)
   (close-tid  "close_tid"  fixnum?)
   (after-str  "after_str"  string?)
   (extra-toks #f           list?)
   (slice-str  "slice_str"  string?))
  invariant: (lambda (tc)
               (and (fx>= (open-span-tail-ctx-pos0 tc) 0)
                    (fx>= (open-span-tail-ctx-pos1 tc) (open-span-tail-ctx-pos0 tc))
                    (fx>= (open-span-tail-ctx-body-n tc) 0))))

;; Typed `:std/interface` protocol for Stage-C greedy open-span speculative runners
;; (pure-attention DFlash OR recurrent GDN + native MTP with `0-ULP` rewind).
(interface OpenSpanRunnerIface
  (init-prompt!)
  (pre-delta!      (first-tok : :fixnum))
  (sync-mtp-delta! (pos0 : :fixnum) (toks : :list))
  (sync-kv!)
  (rewind-to!      (rtgt : :fixnum))
  (run-span!       (cur-tok : :fixnum) (max-n : :fixnum)
                   on-tok! flush-wave! stop?-fn
                   (warm-continue? : :boolean) on-extra-tok!-opt))

(defstruct closure-open-span-runner
  ((init-fn      : :procedure)
   (pre-delta-fn : :procedure)
   (sync-mtp-fn  : :procedure)
   (sync-kv-fn   : :procedure)
   (rewind-fn    : :procedure)
   (run-fn       : :procedure))
  transparent: #t
  final: #t)

(defmethod {init-prompt! closure-open-span-runner}
  (lambda (self) ((closure-open-span-runner-init-fn self))))
(defmethod {pre-delta! closure-open-span-runner}
  (lambda (self first-tok) ((closure-open-span-runner-pre-delta-fn self) first-tok)))
(defmethod {sync-mtp-delta! closure-open-span-runner}
  (lambda (self pos0 toks) ((closure-open-span-runner-sync-mtp-fn self) pos0 toks)))
(defmethod {sync-kv! closure-open-span-runner}
  (lambda (self) ((closure-open-span-runner-sync-kv-fn self))))
(defmethod {rewind-to! closure-open-span-runner}
  (lambda (self rtgt) ((closure-open-span-runner-rewind-fn self) rtgt)))
(defmethod {run-span! closure-open-span-runner}
  (lambda (self cur-tok max-n on-tok! flush-wave! stop?-fn warm-continue? on-extra-tok!-opt)
    ((closure-open-span-runner-run-fn self)
     cur-tok max-n on-tok! flush-wave! stop?-fn warm-continue? on-extra-tok!-opt)))

(def (make-closure-open-span-runner-iface init-fn pre-delta-fn sync-mtp-fn sync-kv-fn rewind-fn run-fn)
  (OpenSpanRunnerIface
    (make-closure-open-span-runner init-fn pre-delta-fn sync-mtp-fn sync-kv-fn rewind-fn run-fn)))

(def DecodeStructuralGrammarFeatureContract
  (make-feature-scope-contract
    'decode/structural-grammar-feature
    'structural-grammar
    'decode-single-authority-structural-grammar
    'decode-gerbil-parser-lr-structural-zero-dram-engine
    required-export-slot: 'grammar-registry))
