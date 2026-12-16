;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Policy for Serving Acceleration Convergence:
;;;   1. Quiescent deferred dense weight-arena + megakernel upgrade after
;;;      non-blocking cold Turn-1 deferral.
;;;   2. Fail-closed cross-model Trace-JIT scope isolation on slot hot-swap.
;;;   3. Strict 0-ULP bounded Trace-JIT macro-draft grafting and deterministic
;;;      span observation gating.
;;;   4. Monotonic active acceleration tier-mask accounting and bounded strided
;;;      weight-file prefetch offset planning.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO mutable globals, ZERO host paths.

(export
  deferred-arena-upgrade-admissible?
  trace-jit-slot-scope-valid?
  trace-jit-graft-budget
  trace-jit-observe-admissible?
  serving-acceleration-tier-mask
  weight-prefetch-stride-offsets
  natural-fork-turn-admissible?
  natural-fork-hole-token-budget
  lightweight-accel-floor-ram-mb
  natural-fork-corouter-admissible?
  natural-fork-stream-cursor-step)

;; Admit deferred synchronous dense weight-arena + megakernel upgrade ONLY for
;; dense models (`not has-moe?`) whose arena is not yet attached, when explicitly
;; allowed on a quiescent worker (`active-turns == 0`) with positive estimated
;; arena bytes and sufficient free RAM above `floor-ram-mb`.
(def (deferred-arena-upgrade-admissible?
       (has-moe? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum))
  => :boolean
  (and (not has-moe?)
       (not arena-attached?)
       allow-sync-pack?
       (fx= active-turns 0)
       (fx> est-pack-mb 0)
       (fx>= avail-ram-mb (fx+ est-pack-mb floor-ram-mb))))

;; Fail-closed cross-model isolation guard for a worker-resident Trace-JIT
;; bridge: BOTH active slot ID and active vocab size must be positive and match
;; the bridge's bound slot and vocab size.
(def (trace-jit-slot-scope-valid?
       (jit-slot : :fixnum)
       (active-slot : :fixnum)
       (jit-vocab : :fixnum)
       (active-vocab : :fixnum))
  => :boolean
  (and (fx> jit-slot 0)
       (fx= jit-slot active-slot)
       (fx> jit-vocab 0)
       (fx= jit-vocab active-vocab)))

;; Compute exact bounded count of relocatable 0-ULP Trace-JIT macro-draft tokens
;; admissible for grafting into the active verify wave. Returns 0 when not
;; lossless, under stochastic sampling, when gamma cap is exhausted, when the
;; tree is already at `graft-cap`, or when `macro-len <= 0`.
(def (trace-jit-graft-budget
       (lossless? : :boolean)
       (stoch? : :boolean)
       (cap-g : :fixnum)
       (cur-tree-n : :fixnum)
       (graft-cap : :fixnum)
       (macro-len : :fixnum))
  => :fixnum
  (if (or (not lossless?)
          stoch?
          (fx<= cap-g 0)
          (fx<= macro-len 0)
          (fx>= cur-tree-n graft-cap))
    0
    (let ((rem (fx- graft-cap cur-tree-n)))
      (fxmax 0 (fxmin macro-len (fxmin rem cap-g))))))

;; Admit a target-verified token span into deterministic L2 Trace-JIT storage
;; ONLY when sampling is deterministic (`not stoch?`) and span length falls
;; inside `[min-macro .. max-macro]`.
(def (trace-jit-observe-admissible?
       (verified-len : :fixnum)
       (min-macro : :fixnum)
       (max-macro : :fixnum)
       (stoch? : :boolean))
  => :boolean
  (and (not stoch?)
       (fx>= verified-len min-macro)
       (fx<= verified-len max-macro)))

;; Deterministic bitmask encoding active serving acceleration tiers:
;;   bit 0 (1)  = superstage fusion
;;   bit 1 (2)  = MIMO flash
;;   bit 2 (4)  = packed weight arena
;;   bit 3 (8)  = persistent megakernel VM
;;   bit 4 (16) = Trace-JIT wave bridge
(def (serving-acceleration-tier-mask
       (has-superstage? : :boolean)
       (has-mimo? : :boolean)
       (has-q4gpu? : :boolean)
       (has-pvm? : :boolean)
       (has-trace-jit? : :boolean))
  => :fixnum
  (fx+ (if has-superstage? 1 0)
       (fx+ (if has-mimo? 2 0)
            (fx+ (if has-q4gpu? 4 0)
                 (fx+ (if has-pvm? 8 0)
                      (if has-trace-jit? 16 0))))))

;; Compute deterministic, strictly increasing, in-bounds byte-chunk offsets (in MiB)
;; covering head, interior, and tail regions of a weight file within `budget-mb`.
(def (weight-prefetch-stride-offsets
       (file-mb : :fixnum)
       (budget-mb : :fixnum)
       (chunk-mb : :fixnum))
  => :list
  (if (or (fx<= file-mb 0) (fx<= budget-mb 0) (fx<= chunk-mb 0))
    '()
    (let* ((eff-bud  (fxmin file-mb budget-mb))
           (n-chunks (fxmax 1 (fxquotient eff-bud chunk-mb))))
      (cond
        ((fx<= file-mb chunk-mb) '(0))
        ((fx<= n-chunks 1) '(0))
        (else
         (let* ((max-off (fx- file-mb chunk-mb))
                (denom   (fx- n-chunks 1)))
           (let lp ((i 0 :- :fixnum) (prev -1 :- :fixnum) (acc '() :- :list))
             => :list
             (if (fx>= i n-chunks)
               (reverse acc)
               (let* ((raw (quotient (* i max-off) denom))
                      (off (fxmin max-off (fxmax 0 (:- raw :fixnum)))))
                 (if (fx> off prev)
                   (lp (fx+ i 1) off (cons off acc))
                   (lp (fx+ i 1) prev acc)))))))))))

;; Admit live `K = 1` zero-prompt `StreamingNaturalFork` (`Trigger A / Trigger B`)
;; ONLY on deterministic, non-thinking, non-b1-baseline turns with positive prompt
;; length, sufficient token budget (`>= 64`), and KV room (`pos + max-toks < max-seq`).
(def (natural-fork-turn-admissible?
       (stoch? : :boolean)
       (think-mode? : :boolean)
       (b1-only? : :boolean)
       (prompt-len : :fixnum)
       (max-toks : :fixnum)
       (kv-pos : :fixnum)
       (max-seq : :fixnum))
  => :boolean
  (and (not stoch?)
       (not think-mode?)
       (not b1-only?)
       (fx> prompt-len 0)
       (fx>= max-toks 64)
       (fx>= kv-pos 0)
       (fx< (fx+ kv-pos max-toks) max-seq)))

;; Bounded per-hole token budget for `W >= 2` parallel `M-Cone` lanes inside
;; remaining response budget `rem-toks` and KV headroom `kv-headroom`.
(def (natural-fork-hole-token-budget
       (rem-toks : :fixnum)
       (eff-lanes : :fixnum)
       (kv-headroom : :fixnum))
  => :fixnum
  (if (or (fx<= rem-toks 0) (fx< eff-lanes 2) (fx<= kv-headroom 0))
    0
    (let* ((per-rem (fxquotient rem-toks eff-lanes))
           (per-kv  (fxmax 0 (fx- (fxquotient kv-headroom eff-lanes) 24)))
           (capped  (fxmin 64 (fxmin per-rem per-kv))))
      (if (fx>= capped 16) capped 0))))

;; Lightweight GPU accelerator (`<= 64 MiB`: `CertifiedSuper32`,
;; `HolographicMoeCoRouter`, `ExactBitplaneLmHeadPruner`) RAM headroom floor,
;; decoupled from the heavy `2.2 GiB` dense `Q4GpuWeightArena` floor (`8192 MiB`).
;; Always bounded in `[0, min(heavy-floor-ram-mb, 2048)]`.
(def (lightweight-accel-floor-ram-mb (heavy-floor-ram-mb : :fixnum)) => :fixnum
  (if (fx<= heavy-floor-ram-mb 0)
    0
    (fxmin heavy-floor-ram-mb 2048)))

;; Admit temporary `ArgmaxInvariantCert.` promotion on an already-attached
;; `HolographicMoeCoRouter` during `M-Cone` waves (`3 <= eff-lanes <= 16`)
;; strictly on MoE models, deterministic turns, with cleared 2-wave SLC ring.
(def (natural-fork-corouter-admissible?
       (has-moe? : :boolean)
       (corouter-live? : :boolean)
       (stoch? : :boolean)
       (slc-cleared? : :boolean)
       (eff-lanes : :fixnum))
  => :boolean
  (and has-moe?
       corouter-live?
       (not stoch?)
       slc-cleared?
       (fx>= eff-lanes 3)
       (fx<= eff-lanes 16)))

;; Monotonic progressive in-order streaming cursor transition over `n-lanes`:
;; returns `(values next-idx emit-live? advance?)`.
;;   - Active incomplete lane: stays at `cur-idx` and streams tokens live.
;;   - Completed lane: advances `cur-idx + 1` to flush buffered lanes in order.
;;   - Saturated (`cur-idx >= n-lanes`): idempotent `(values n-lanes #f #f)`.
(def (natural-fork-stream-cursor-step
       (cur-idx : :fixnum)
       (n-lanes : :fixnum)
       (cur-done? : :boolean))
  (let ((tot (fxmax 0 n-lanes))
        (cur (fxmax 0 cur-idx)))
    (cond
      ((fx>= cur tot) (values tot #f #f))
      (cur-done?      (values (fx+ cur 1) #f #t))
      (else           (values cur #t #f)))))
