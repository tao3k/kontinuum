;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Tile-Cliff, Streaming-AST Multi-Hop, & Auxiliary Preemption Laws
;;; (`std/decoding/tile-cliff-and-ast-laws.ss`).
;;;
;;; Re-exported transparently by `std/decoding/objects.ss`.
;;; Strictly ZERO C/FFI, ZERO upward imports.

(declare (block) (standard-bindings) (extended-bindings))

(import "funcs.ss"
        "syntax.ss")

(export
  tile-cliff-crossing-admissible?
  tile-cliff-crossing-admissible?/explain
  tile-cliff-crossing-admissible?/meta
  tile-cliff-verify-cap
  tile-cliff-verify-cap/cfg
  tile-cliff-verify-cap/meta
  ast-multihop-chain-budget
  ast-multihop-chain-budget/cfg
  ast-multihop-chain-budget/meta
  ast-indent-continuation-admissible?
  ast-indent-continuation-admissible?/explain
  ast-indent-continuation-admissible?/meta
  ast-dflash-unavailable-rescue-admissible?
  ast-dflash-unavailable-rescue-admissible?/explain
  ast-dflash-unavailable-rescue-admissible?/meta
  ast-rescue-effective-width
  aux-verify-width-cliff-cap
  aux-verify-width-cliff-cap/cfg
  aux-verify-width-cliff-cap/meta
  aux-preempt-prefetch-aware?
  aux-preempt-prefetch-aware?/explain
  aux-preempt-prefetch-aware?/meta
  aux-preempt-context-match-admissible?
  aux-preempt-context-match-admissible?/explain
  aux-preempt-context-match-admissible?/meta
  dead-token-horizon-cap)

;; Pure Lean-bound Shannon Hardware-Tile-Cliff Crossing Admission Law.
(decoding-gate-chain tile-cliff-crossing-admissible?
  authority:  'tile-cliff-arbiter
  invariants: '(tile-cliff-throughput-dominance lossless-0ulp)
  inputs:     ((tile-m : :fixnum)
               (cand-w : :fixnum)
               (base-el-milli : :fixnum)
               (ext-gain-milli : :fixnum)
               (tau-tile-us : :fixnum)
               (tau-over-us : :fixnum))
  rules:
    (((fx<= cand-w tile-m) => (allow within-hardware-tile-quantum))
     ((or (fx<= tau-tile-us 0) (fx<= tau-over-us 0)
          (fx<= base-el-milli 0) (fx<= ext-gain-milli 0))
      => (reject missing-tile-cliff-telemetry))
     ((> (* (+ base-el-milli ext-gain-milli) tau-tile-us)
         (* base-el-milli tau-over-us))
      => (allow tile-cliff-throughput-dominant))
     (else => (reject tile-cliff-throughput-regression))))

;; Pure Lean-bound Hardware-Tile-Cliff Verify-Cap Law.
(decoding-law tile-cliff-verify-cap
  stage:      topology
  law:        'Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.tileCliffVerifyCap
  invariants: '(bounded-by-raw-cap positive-cap tile-cliff-throughput-dominance lossless-0ulp)
  sealed:     ((min-tile-quantum 2))
  tunable:    ((hw-tile-m 8 (4 16) tokens))
  inputs:     ((raw-cap : :fixnum)
               (base-el-milli : :fixnum)
               (ext-gain-milli : :fixnum)
               (tau-tile-us : :fixnum)
               (tau-over-us : :fixnum))
  output:     :fixnum
  body:
    (let ((rc (fxmax 1 raw-cap))
          (tm (fxmax min-tile-quantum hw-tile-m)))
      (if (fx<= rc tm)
        rc
        (if (tile-cliff-crossing-admissible? tm rc base-el-milli ext-gain-milli tau-tile-us tau-over-us)
          rc
          tm))))

;; Pure Lean-bound Multi-Hop Streaming AST Chain Budget Law.
(decoding-law ast-multihop-chain-budget
  stage:      budget
  law:        'Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.astMultihopChainBudget
  invariants: '(prose-zero-budget bounded-by-avail-and-max lossless-0ulp)
  sealed:     ((min-multihop-len 2))
  tunable:    ((ast-multihop-cap 6 (2 12) tokens))
  inputs:     ((max-chain : :fixnum)
               (avail-slots : :fixnum)
               (in-code? : :boolean))
  output:     :fixnum
  body:
    (if (or (not in-code?) (fx< avail-slots min-multihop-len) (fx< max-chain min-multihop-len))
      0
      (fxmin avail-slots (fxmin max-chain (fxmax min-multihop-len ast-multihop-cap)))))

;; Pure Lean-bound Block-Indentation Continuation Gate.
(decoding-gate-chain ast-indent-continuation-admissible?
  authority:  'streaming-ast-indent
  invariants: '(prose-safe string-literal-safe lossless-0ulp)
  inputs:     ((in-code? : :boolean)
               (after-nl? : :boolean)
               (last-line-colon? : :boolean)
               (indent-tok-valid? : :boolean)
               (in-string? : :boolean))
  rules:
    (((not in-code?) => (reject indent-outside-code))
     (in-string? => (reject indent-inside-string-literal))
     ((not after-nl?) => (reject indent-not-after-newline))
     ((not last-line-colon?) => (reject indent-no-block-colon))
     ((not indent-tok-valid?) => (reject indent-token-unobserved))
     (else => (allow indent-continuation-admitted))))

;; Pure Lean-bound DFlash-Unavailable Zero-GPU Streaming-AST Rescue Law.
(decoding-gate-chain ast-dflash-unavailable-rescue-admissible?
  authority:  'streaming-ast-rescue
  invariants: '(dflash-non-interference prose-safe bounded-width lossless-0ulp)
  inputs:     ((dflash-avail? : :boolean)
               (in-code? : :boolean)
               (symbol-exact? : :boolean)
               (ast-len : :fixnum)
               (df-cap : :fixnum))
  rules:
    ((dflash-avail? => (reject dflash-active-no-rescue))
     ((fx< df-cap 2) => (reject verify-cap-too-small))
     ((fx< ast-len 2) => (reject ast-chain-too-short))
     ((and (not in-code?) (not symbol-exact?)) => (reject prose-without-exact-symbol))
     (else => (allow ast-rescue-admitted))))

(def (ast-rescue-effective-width
       (dflash-avail? : :boolean) (in-code? : :boolean) (symbol-exact? : :boolean)
       (ast-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (if (ast-dflash-unavailable-rescue-admissible? dflash-avail? in-code? symbol-exact? ast-len df-cap)
    (fxmin ast-len df-cap)
    1))

;; Pure Lean-bound Universal Auxiliary Drafter M-Tile Cliff Verify-Cap Law.
(decoding-law aux-verify-width-cliff-cap
  stage:      topology
  law:        'Pillar8PlainChatOoppAuxCliffAndHorizonLaw.auxVerifyWidthCliffCap
  invariants: '(bounded-by-inputs m-tile-cliff-dominance lossless-0ulp)
  sealed:     ((min-tile-quantum 2))
  tunable:    ((aux-cliff-tile-m 8 (4 16) tokens))
  inputs:     ((aux-n : :fixnum)
               (raw-cap : :fixnum)
               (r-bps : :fixnum)
               (tau8-milli : :fixnum)
               (tau16-milli : :fixnum))
  output:     :fixnum
  body:
    (let* ((eff-n (fxmin (fxmax 1 aux-n) (fxmax 1 raw-cap)))
           (tm    (fxmax min-tile-quantum aux-cliff-tile-m)))
      (cond
        ((fx<= eff-n tm) eff-n)
        ((fx<= tau16-milli tau8-milli) eff-n)
        ((or (fx<= tau8-milli 0) (fx<= r-bps 0)) tm)
        (else
         (let* ((base-w     (* tm 10000))
                (extra-gain (* (fx- eff-n tm) r-bps)))
           (if (> (* (+ base-w extra-gain) tau8-milli)
                  (* base-w tau16-milli))
             eff-n
             tm))))))

;; Pure Lean-bound Prefetch-Preserving Auxiliary Preemption Gate.
(decoding-gate-chain aux-preempt-prefetch-aware?
  authority:  'prefetch-preserving-aux-arbiter
  invariants: '(zero-wasted-ready-prefetch-discards lossless-0ulp)
  inputs:     ((aux-n : :fixnum)
               (min-len : :fixnum)
               (df-on? : :boolean)
               (df-ready? : :boolean)
               (df-pf-hit? : :boolean)
               (tj-pre? : :boolean)
               (base-eligible? : :boolean))
  rules:
    (((or (not base-eligible?) (fx<= aux-n 1)) => (reject aux-ineligible-or-trivial))
     ((or (not df-on?) (not df-ready?)) => (allow dflash-inactive-aux-fallback))
     ((and df-pf-hit? (not tj-pre?)) => (reject preserve-ready-dflash-prefetch))
     ((and df-pf-hit? tj-pre? (fx< aux-n min-len)) => (reject tj-too-short-for-prefetch-discard))
     ((or tj-pre? (fx>= aux-n min-len)) => (allow aux-preempt-admitted))
     (else => (reject aux-below-min-len))))

;; Pure Lean-bound Context-Match-Guarded Neural-Drafter Dominance Gate.
(decoding-gate-chain aux-preempt-context-match-admissible?
  authority:  'neural-drafter-dominance-arbiter
  invariants: '(no-short-context-hijack zero-wasted-ready-prefetch-discards lossless-0ulp)
  inputs:     ((aux-n : :fixnum)
               (match-len : :fixnum)
               (min-len : :fixnum)
               (min-ctx-match : :fixnum)
               (df-on? : :boolean)
               (df-ready? : :boolean)
               (df-pf-hit? : :boolean)
               (tj-pre? : :boolean)
               (base-eligible? : :boolean))
  rules:
    (((or (not base-eligible?) (fx<= aux-n 1)) => (reject aux-ineligible-or-trivial))
     ((or (not df-on?) (not df-ready?)) => (allow neural-drafter-inactive-aux-fallback))
     ((and df-pf-hit? (not tj-pre?)) => (reject preserve-ready-neural-prefetch))
     ((and df-pf-hit? tj-pre? (fx< aux-n min-len)) => (reject tj-too-short-for-prefetch-discard))
     (tj-pre? => (allow verified-trace-jit-preempt))
     ((and (fx>= aux-n min-len)
           (fx>= match-len (clamp-fx min-ctx-match 3 12)))
      => (allow deep-context-aux-preempt-admitted))
     (else => (reject short-context-match-preserve-neural-drafter))))

;; Pure Lean-bound Dead-Token Horizon Conservation Law.
(def (dead-token-horizon-cap (cfg-blk : :fixnum) (max-verify-cap : :fixnum := 0)) => :fixnum
  (def raw (if (fx> max-verify-cap 0) (fxmin cfg-blk max-verify-cap) cfg-blk))
  (cond ((fx>= raw 16) 16)
        ((fx>= raw 8)   8)
        (else           4)))
