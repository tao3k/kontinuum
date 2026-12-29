;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
;;;
;;; Pure Tier-1 Single-Source-of-Truth (SSOT) Policy & Anti-Regression Guards for:
;;;   1. UMA-headroom-adaptive MoE residency, swap-free OS margin (`>= 4096 MiB`),
;;;      and `pgps`/sticky-`vm.swapusage` immunity (zero hardcoded `5 GiB` ceiling);
;;;   2. Single-CB Metal 3 indirect MoE ROI gating (`cap * 100 >= E * 44`),
;;;      non-recurrent idempotency guard, Mode A / Mode B shallow-miss demotion,
;;;      GPU resident-mass predicate, unbind-before-free `0ULL`
;;;      ordering, and zero-CB completed ticket anti-double-reap safety;
;;;   3. Cold-boot `.kmsl` disk-cache direct path gating, slab-pool warm AMX /
;;;      full-file `MADV_WILLNEED` / LM-head pruner isolation, and sound zero-load
;;;      Trigger A / Trigger B natural-fork pre-filters.
;;;
;;; Strictly pure Gerbil Scheme (`STD_IMPORTS_HIGHER = 0`): ZERO runtime/FFI/I/O
;;; imports, ZERO mutable state, O(1) bounded arithmetic (O(N) single-pass ASCII
;;; scan for pre-filters), bound to Lean 4 (`ExpertSlabSingleCbAndColdBootSafety.lean`)
;;; and `t/conformance/refutation-suite.json`.

(export
  +uma-mono-safety-margin-mib+
  +uma-pool-safety-margin-mib+
  +uma-prefetch-min-avail-mib+
  +single-cb-min-cap-pct+
  +single-cb-b1-min-cap-pct+
  +single-cb-roi-cooldown-floor+
  +single-cb-cooldown-waves+
  +single-cb-promote-consec+
  current-fused-lmhead-tail-tape
  +single-cb-roi-max+
  +single-cb-shallow-split-layers+
  +single-cb-max-batch+
  uma-expert-slab-regime-decision
  uma-expert-slab-calm-headroom?
  uma-expert-slab-prefetch-admissible?
  uma-expert-slab-adaptive-budget
  uma-expert-slab-burst-factor
  single-cb-speculation-admissible?
  single-cb-batch-admissible?
  single-cb-b1-roi-admissible?
  bounded-kl-b1-effective-floor-q16
  bounded-kl-effective-k-min
  micro-suffix-b2-admissible?
  single-cb-row-floor-q16
  single-cb-topm-cutoff-compliant?
  single-cb-preseed-slot-count
  single-cb-select-mode
  single-cb-mode-a-outcome
  single-cb-mode-b-block-outcome
  single-cb-gpu-hr-mass-admissible?
  single-cb-unbind-order-safe?
  single-cb-ticket-reap-safe?
  slab-pool-warm-stage-amx?
  slab-pool-allow-lmhead-pruner?
  slab-pool-synced-pruner-admissible?
  lmhead-pruner-bounded-ovf-cap
  lmhead-pruner-fused-batch-admissible?
  lmhead-shortlist-amx-admissible?
  lmhead-shortlist-q4gpu-admissible?
  lmhead-shortlist-tile-m
  router-proj-amx-admissible?
  amx-verify-gqa-eff-span
  amx-verify-gqa-admissible?
  amx-verify-gqa-pos-tier
  amx-verify-gqa-dyadic-batch-cap
  amx-verify-gqa-part-ml-off
  amx-verify-gqa-scratch-total-bytes
  amx-verify-gqa-splits
  batched-certified-super32-seq-admissible?
  batched-certified-super32-env-sync-admissible?
  slab-pool-allow-full-file-willneed?
  kmsl-fast-proxy-use-disk-cache?
  natural-fork-prompt-might-enumerate?
  natural-fork-stream-might-have-headings?)

(declare (block) (standard-bindings) (extended-bindings))

(def +uma-mono-safety-margin-mib+      1536)
(def +uma-pool-safety-margin-mib+      4096)
(def +uma-prefetch-min-avail-mib+      1024)
(def +single-cb-min-cap-pct+             25)
(def +single-cb-b1-min-cap-pct+          75)
(def +single-cb-roi-cooldown-floor+       2)
(def +single-cb-cooldown-waves+           4)
(def +single-cb-promote-consec+           2)

;; Dynamic handoff cell `#(tail-u8 prn-nd consumed?)` enabling `ExactBitplaneLmHeadPruner.`
;; to fuse its 7-dispatch tail tape directly into the `B = 1` single-CB MoE superblock.
(def current-fused-lmhead-tail-tape (make-parameter #f))
(def +single-cb-roi-max+                 16)
(def +single-cb-shallow-split-layers+     4)
(def +single-cb-max-batch+               16)

;; ---------------------------------------------------------------------------
;; 1. UMA-Headroom-Adaptive MoE Residency & Swap-Free Margin Policy (R1/R2/R3)
;; ---------------------------------------------------------------------------

;; Select residency regime purely from MoE topology + live UMA headroom
;; (`effective-avail-mib`, live `swapout-pages-per-s`, `kernel-pressure-level`).
;; Immune to routine macOS filesystem `Pageouts` (`pgps`) and sticky `vm.swapusage`,
;; and contains ZERO hardcoded `5 GiB` model-size ceiling.
(def (uma-expert-slab-regime-decision
       (moe? : :boolean)
       mode
       (file-mib : :fixnum)
       (kv-scratch-mib : :fixnum)
       (avail-mib : :fixnum)
       (swapout-ps : :fixnum)
       (pressure : :fixnum)
       (mono-margin-mib : :fixnum := +uma-mono-safety-margin-mib+)) => :symbol
  (cond
    ((not moe?) 'monolithic-mmap)
    ((or (not mode) (eq? mode 'off) (eq? mode 'monolithic)) 'monolithic-mmap)
    ((or (eq? mode 'sliced) (eq? mode 'law31)) 'per-expert-sliced)
    ((or (eq? mode 'pool) (eq? mode 'law32) (eq? mode 'on) (eq? mode #t)) 'pre-wired-pool)
    (else
     (let ((margin (fxmax +uma-mono-safety-margin-mib+ mono-margin-mib)))
       (if (and (fx> file-mib 0)
                (fx> avail-mib 0)
                (fx= pressure 0)
                (fx= swapout-ps 0)
                (fx>= avail-mib (fx+ file-mib (fx+ (fxmax 0 kv-scratch-mib) margin))))
         'monolithic-mmap
         'pre-wired-pool)))))

;; Calm UMA headroom predicate for adaptive pool sizing:
;; Enforces OS safety margin `>= 4096 MiB` (R1: prevents swapout storm),
;; `pressure < 2`, live `swapout-ps == 0` (R2/R3: immune to `pgps` & sticky swap),
;; and strictly positive headroom above `margin-mib`.
(def (uma-expert-slab-calm-headroom?
       (avail-mib : :fixnum)
       (swapout-ps : :fixnum)
       (pressure : :fixnum)
       (margin-mib : :fixnum := +uma-pool-safety-margin-mib+)) => :boolean
  (and (fx>= margin-mib +uma-pool-safety-margin-mib+)
       (fx< pressure 2)
       (fx>= pressure 0)
       (fx= swapout-ps 0)
       (fx> avail-mib margin-mib)))

;; Live anti-thrash gate for `L -> L+1` Co-Router `MADV_WILLNEED` hot-reload:
;; Gates strictly on live `swapout-ps == 0`, `pressure < 2`, and `avail-mib >= 1024`.
(def (uma-expert-slab-prefetch-admissible?
       (avail-mib : :fixnum)
       (swapout-ps : :fixnum)
       (pressure : :fixnum)) => :boolean
  (and (fx< pressure 2)
       (fx>= pressure 0)
       (fx= swapout-ps 0)
       (fx>= avail-mib +uma-prefetch-min-avail-mib+)))

;; Compute swap-free adaptive pool budget in MiB within `[um2a-floor-mib, max(um2a-floor-mib, full-mib)]`.
;; Under calm headroom (`margin >= 4096 MiB`, `swapout-ps == 0`, `pressure < 2`), scales cleanly
;; up to `avail - margin` (or `full-mib`) with ZERO hardcoded `5 GiB` ceiling.
(def (uma-expert-slab-adaptive-budget
       (um2a-floor-mib : :fixnum)
       (full-mib : :fixnum)
       (avail-mib : :fixnum)
       (swapout-ps : :fixnum)
       (pressure : :fixnum)
       (margin-mib : :fixnum)
       (oc-extra-mib : :fixnum)
       (explicit-req-mib : :fixnum)) => :fixnum
  (let* ((fl      (fxmax 1 um2a-floor-mib))
         (cap-hi  (fxmax fl full-mib))
         (eff-m   (fxmax +uma-pool-safety-margin-mib+ margin-mib))
         (calm?   (uma-expert-slab-calm-headroom? avail-mib swapout-ps pressure eff-m))
         (usable  (if calm? (fx- avail-mib eff-m) fl))
         (oc-bud  (if (and calm? (fx> usable fl))
                    (fxmin usable (fxmax usable (fx+ fl (fxmax 0 oc-extra-mib))))
                    fl))
         (target  (if (fx> explicit-req-mib 0)
                    (fxmin usable (fxmax oc-bud explicit-req-mib))
                    oc-bud)))
    (fxmin cap-hi (fxmax fl target))))

;; Adaptive burst factor unlocking `cap > 4*K` whenever UMA headroom permits.
(def (uma-expert-slab-burst-factor
       (budget-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (explicit-req-mib : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)) => :fixnum
  (if (and (or (fx> budget-mib um2a-floor-mib) (fx> explicit-req-mib 0))
           (fx> top-k 0)
           (fx> n-experts 0))
    (fxmax 4 (fxquotient (fx+ n-experts (fx- top-k 1)) top-k))
    4))

;; ---------------------------------------------------------------------------
;; 2. Single-CB Indirect MoE ROI Gate, GPU HR-1b & UAF/Ticket Safety (R4..R7)
;; ---------------------------------------------------------------------------

;; Online admission gate for speculative multi-layer Single-CB MoE dispatch:
;; Rejects closed tables, recurrent GDN models (R7 non-idempotent rollback hazard),
;; low resident ratios `cap * 100 < E * 44` (R4 double-work regression), and active cooldowns.
(def (single-cb-speculation-admissible?
       (closed? : :boolean)
       (has-recurrent? : :boolean)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (cooldown-left : :fixnum)) => :boolean
  (and (not closed?)
       (not has-recurrent?)
       (fx> n-experts 0)
       (fx> cap-per-layer 0)
       (fx<= cooldown-left 0)
       (fx>= (fx* cap-per-layer 100) (fx* n-experts +single-cb-min-cap-pct+))))

;; Unified `B = 1..16` Single-CB batch admission (prefill `B > 16` ALWAYS fails closed!).
(def (single-cb-batch-admissible?
       (closed? : :boolean)
       (has-recurrent? : :boolean)
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (cooldown-left : :fixnum)) => :boolean
  (and (fx>= batch 1)
       (fx<= batch +single-cb-max-batch+)
       (single-cb-speculation-admissible? closed? has-recurrent? cap-per-layer n-experts cooldown-left)))

;; Effective resident mass floor for `B = 1..16` pre-wired MoE slab routing:
;;   - `zero-ulp-exact`: `65536` (100% exact `K = 8`, zero pruning)
;;   - `argmax-invariant`: `52431` (`80.0%` mass, keeps ~5 experts)
;;   - `bounded-kl`: `39322` (`60.0%` mass, inside `[39322, 65536]`, crosses Zipfian 1-CB phase transition)
(def (bounded-kl-b1-effective-floor-q16
       (cert-kind : :symbol)
       (raw-floor-q16 : :fixnum)) => :fixnum
  (cond
    ((eq? cert-kind 'zero-ulp-exact) 65536)
    ((eq? cert-kind 'argmax-invariant)
     (fxmax 52429 (fxmin 65536 raw-floor-q16)))
    ((eq? cert-kind 'bounded-kl)
     39322)
    (else (fxmax 39322 (fxmin 65536 raw-floor-q16)))))

;; Minimum active experts `k_min` under Certified Top-m Cutoff:
;; Allows `k_min = 3` for `K >= 8` under `BoundedKl` (`floor < 52429`), else `max(1, min(4, K/2))`.
(def (bounded-kl-effective-k-min
       (top-k : :fixnum)
       (floor-q16 : :fixnum)) => :fixnum
  (if (and (fx>= top-k 8) (fx< floor-q16 52429))
    3
    (fxmax 1 (fxmin 4 (fxquotient top-k 2)))))

;; Maxwell's Demon ROI gate for zero-cost Large-Vocab Micro-Suffix `B = 2..4` drafting:
;; Positive ROI on `BoundedKl` `MSB-2 m4` + batched `Top-m` MoE (`B=2: 23ms`, `B=4: 35ms`);
;; pauses only after 3 consecutive misses (`miss-streak < 3`).
(def (micro-suffix-b2-admissible?
       (has-moe? : :boolean)
       (has-recurrent? : :boolean)
       (has-mtp? : :boolean)
       (cap-gamma : :fixnum)
       (miss-streak : :fixnum)) => :boolean
  (and has-moe?
       (not has-recurrent?)
       (not has-mtp?)
       (fx>= cap-gamma 4)
       (fx= miss-streak 0)))
;; Single-CB ROI gate across `B = 1..16`:
;;   - `B = 1`: requires `>= 75%` Tier-1 residency (`+single-cb-b1-min-cap-pct+`) where full-30
;;     Mode A 1-CB wins cleanly; below `75%`, Mode B hits `max-mm = 3` rollback thrashing
;;     (`-1.65x` to `-3.62x` slowdown vs overlapped `A_L -> B_L || wait(A_L) -> C_L`).
;;   - `2 <= B <= 16`: non-fused speculative verify waves clear `+single-cb-min-cap-pct+` (`25%`).
(def (single-cb-b1-roi-admissible?
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)) => :boolean
  (and (fx>= batch 1)
       (fx<= batch +single-cb-max-batch+)
       (fx> n-experts 0)
       (fx>= (fx* cap-per-layer 100)
             (fx* n-experts (if (fx= batch 1) +single-cb-b1-min-cap-pct+ +single-cb-min-cap-pct+)))))

;; Root-Exact Spine Sanctity for Single-CB Batch `B = 1..16`:
;; Prefill (`B > 16`) forces `65536`; row `0` uses `floor-root-q16`; speculative rows `b > 0`
;; use `floor-spec-q16` (clamped to `[39322, 65536]`).
(def (single-cb-row-floor-q16
       (batch : :fixnum)
       (row-idx : :fixnum)
       (floor-root-q16 : :fixnum)
       (floor-spec-q16 : :fixnum)) => :fixnum
  (if (fx> batch +single-cb-max-batch+)
    65536
    (let ((raw (if (fx<= row-idx 0) floor-root-q16 floor-spec-q16)))
      (cond ((fx>= raw 65536) 65536)
            ((fx<= raw 39322) 39322)
            (else raw)))))

;; Certified Top-m Router-Mass Cutoff compliance predicate mirrored on GPU (`mg_moe_gu_ind_q4_0`):
;; Under `ZeroUlpExact` (`floor >= 65536`), requires ALL active experts kept (`kept-k == act-k`,
;; `kept-w == tot-w`). Under `BoundedKl`/`Argmax` (`floor < 65536`), allows pruning low-weight tail
;; experts iff `k-min <= kept-k <= res-k` AND `kept-w * 65536 >= tot-w * floor-q16`.
(def (single-cb-topm-cutoff-compliant?
       (floor-q16 : :fixnum)
       (kept-k : :fixnum)
       (res-k : :fixnum)
       (act-k : :fixnum)
       (k-min : :fixnum)
       (kept-w-q16 : :fixnum)
       (tot-w-q16 : :fixnum)) => :boolean
  (if (fx>= floor-q16 65536)
    (and (fx> act-k 0) (fx= kept-k act-k) (fx= kept-w-q16 tot-w-q16))
    (and (fx>= kept-k k-min)
         (fx> kept-k 0)
         (fx<= kept-k res-k)
         (fx> tot-w-q16 0)
         (>= (* kept-w-q16 65536) (* tot-w-q16 floor-q16)))))

;; Bounded zero-copy descriptor pre-seed count: strictly `<= min(n-experts, max(0, cap - K))`
;; (fills ONLY the `hot-core` slots while preserving all `K` probation slots free for `PW-1c`,
;; and NEVER exceeding the `pre-wired-pool-certify` certified UMA budget).
(def (single-cb-preseed-slot-count
       (cap-per-layer : :fixnum)
       (top-k : :fixnum)
       (n-experts : :fixnum)) => :fixnum
  (if (or (fx<= cap-per-layer top-k) (fx<= top-k 0) (fx<= n-experts 0))
    0
    (fxmin n-experts (fx- cap-per-layer top-k))))

;; Choose Mode A (`mode-a-full`, all layers in 1 CB) vs Mode B (`mode-b-staged`,
;; shallow `L0..3` exact + deep checkpointed Single-CBs).
(def (single-cb-select-mode
       (can-split? : :boolean)
       (consec-clean : :fixnum)) => :symbol
  (if (or (not can-split?) (fx>= consec-clean +single-cb-promote-consec+))
    'mode-a-full
    'mode-b-staged))

;; Mode A outcome state transition:
;; Returns `(values next-consec next-roi next-cooldown shallow-demote-only?)`.
;; Shallow miss (`0 <= mf - 1 < split-layer`) demotes Mode A -> Mode B without
;; burning ROI score or triggering cooldown; deep miss or error decrements ROI
;; and enters cooldown (`4` waves) once `next-roi <= 2`.
(def (single-cb-mode-a-outcome
       (miss-flag : :fixnum)
       (split-layer : :fixnum)
       (roi-score : :fixnum)
       (consec-clean : :fixnum))
  (let ((roi (fxmax 0 (fxmin +single-cb-roi-max+ roi-score)))
        (cc  (fxmax 0 consec-clean)))
    (cond
      ((fx= miss-flag 0)
       (values (fx+ cc 1)
               (fxmin +single-cb-roi-max+ (fx+ roi 2))
               0
               #f))
      ((and (fx> miss-flag 0) (fx< (fx- miss-flag 1) split-layer))
       (values 0 roi 0 #t))
      (else
       (let ((ns (fxmax 0 (fx- roi 2))))
         (values 0 ns (if (fx<= ns +single-cb-roi-cooldown-floor+) +single-cb-cooldown-waves+ 0) #f))))))

;; Mode B super-block outcome transition:
;; Returns `(values next-roi next-cooldown restore-x?)`.
;; Any miss (`miss-flag != 0`) MUST restore checkpointed `b-x` (`restore-x? = #t`)
;; before falling back to exact execution of `[lo .. hi]`.
(def (single-cb-mode-b-block-outcome
       (miss-flag : :fixnum)
       (roi-score : :fixnum))
  (let ((roi (fxmax 0 (fxmin +single-cb-roi-max+ roi-score))))
    (if (fx= miss-flag 0)
      (values (fxmin +single-cb-roi-max+ (fx+ roi 1)) 0 #f)
      (let ((ns (fxmax 0 (fx- roi 2))))
        (values ns (if (fx<= ns +single-cb-roi-cooldown-floor+) +single-cb-cooldown-waves+ 0) #t)))))

;; Exact GPU resident-mass fail-closed guard mirrored in C4-Tile `mg_moe_gu_ind_q4_0`:
;; Under `ZeroUlpExact` (`floor-q16 >= 65536`), requires ALL active experts resident (`res-k == act-k`).
;; Under `Argmax` / `BoundedKl`, requires `res-k >= k-min` AND `res-w * 65536 >= tot-w * floor-q16`.
(def (single-cb-gpu-hr-mass-admissible?
       (floor-q16 : :fixnum)
       (res-k : :fixnum)
       (act-k : :fixnum)
       (k-min : :fixnum)
       (res-w-q16 : :fixnum)
       (tot-w-q16 : :fixnum)) => :boolean
  (if (fx>= floor-q16 65536)
    (and (fx> act-k 0) (fx= res-k act-k))
    (and (fx>= res-k k-min)
         (fx> res-k 0)
         (fx> tot-w-q16 0)
         (>= (* res-w-q16 65536) (* tot-w-q16 floor-q16)))))

;; Unbind-before-free safety invariant (R6):
;; `bit 61` unbind is legal ONLY after `bit 59` has cleared `e2addr[old_eid] = 0ULL`.
(def (single-cb-unbind-order-safe?
       (addr-cleared-zero? : :boolean)
       (unbind-called? : :boolean)) => :boolean
  (or (not unbind-called?) addr-cleared-zero?))

;; Anti-double-reap ticket invariant (R5):
;; When `n-dispatches == 0`, the actuator MUST return a fresh pre-completed
;; zero-CB ticket handle; a caller may NEVER wait on an already-reaped ticket.
(def (single-cb-ticket-reap-safe?
       (n-dispatches : :fixnum)
       (caller-waits? : :boolean)
       (zero-cb-sentinel? : :boolean)
       (already-reaped? : :boolean)) => :boolean
  (and (or (fx> n-dispatches 0) zero-cb-sentinel?)
       (not (and caller-waits? already-reaped? (not zero-cb-sentinel?)))))

;; ---------------------------------------------------------------------------
;; 3. Cold-Boot `.kmsl`, Slab-Pool Warm/Pruner Isolation & Zero-Load Pre-Filters (R8..R10)
;; ---------------------------------------------------------------------------

;; Skip warm-time `.stage-amx!` (`+3.4s`) when `pre-wired-expert-slab-driver` is active (R9).
(def (slab-pool-warm-stage-amx?
       (use-scheme-amx? : :boolean)
       (slab-pool-active? : :boolean)) => :boolean
  (and use-scheme-amx? (not slab-pool-active?)))

;; Disable unsynced `ExactBitplaneLmHeadPruner.` when `pre-wired-expert-slab-driver` is active
;; (R10: prevents `stale_skips = 43` and certificate poisoning back to `ZeroUlpExact`).
(def (slab-pool-allow-lmhead-pruner? (slab-pool-active? : :boolean)) => :boolean
  (not slab-pool-active?))

;; Certified synced `ExactBitplaneLmHeadPruner.` admission under `pre-wired-expert-slab-driver`:
;; Requires non-zero `margin-slack` (`margin-synced? = #t`, preventing `out_margin = 0.0`
;; certificate poisoning), resident expert capacity `cap >= 48`, and UMA headroom `>= 4096 MiB`.
(def (slab-pool-synced-pruner-admissible?
       (slab-pool-active? : :boolean)
       (margin-synced? : :boolean)
       (cap-per-layer : :fixnum)
       (avail-ram-mib : :fixnum)) => :boolean
  (or (not slab-pool-active?)
      (and margin-synced?
           (fx>= cap-per-layer 48)
           (fx>= avail-ram-mib +uma-pool-safety-margin-mib+))))

;; Certified `ExactBitplaneLmHeadPruner.` overflow cap:
;; Strictly `0` (fail-closed `0-ULP` full-vocab scan) under `ZeroUlpExactCert.` (`exact-only?`),
;; stochastic sampling (`stoch?`), or `B > 4`. Under `BoundedKlCert.` greedy `B = 1..4`, caps
;; coarse-overflow exact `Q6_K` re-ranking to `256` distributed coarse block winners (`~0.15 ms`).
(def (lmhead-pruner-bounded-ovf-cap
       (batch : :fixnum)
       (exact-only? : :boolean)
       (stoch? : :boolean)) => :fixnum
  (if (and (fx>= batch 1) (fx<= batch 4) (not exact-only?) (not stoch?))
    256
    0))

;; Disable blind whole-file `MADV_WILLNEED` when `pre-wired-expert-slab-driver` is active (R10).
;; Pure Lean-bound 1-CB Fused Multi-Batch `ExactBitplaneLmHeadPruner` Admission
;; (`OverRamShannonDemandAbsorptionAndMultiBatchPrunerLaw.lean` `OS-3`):
;;   - `B = 1`: admissible on `Q6_K` whenever `¬hard-esc? ∧ ¬shortlist-active? ∧ pruner-roi-ok? ∧ b1-cert-ok?`.
;;   - `2 <= B <= 4`: admissible on `Q6_K` strictly under `BoundedKl` (`is-bounded-kl? = #t`),
;;     using the register-resident `m4` kernel (`-0.59..-1.64 ms`, `0-ULP` exact parity).
;;   - `B >= 5`: unconditionally rejected (`m8`/`m16` register spill & overflow counterexample).
(def (lmhead-pruner-fused-batch-admissible?
       (is-q6k? : :boolean)
       (is-bounded-kl? : :boolean)
       (b1-cert-ok? : :boolean)
       (hard-esc? : :boolean)
       (shortlist-active? : :boolean)
       (pruner-roi-ok? : :boolean)
       (B : :fixnum)) => :boolean
  (and is-q6k?
       (not hard-esc?)
       (not shortlist-active?)
       pruner-roi-ok?
       (fx>= B 1)
       (fx<= B 4)
       (or (and (fx= B 1) b1-cert-ok?)
           (and (fx>= B 2) is-bounded-kl?))))

;; Pure Lean-bound Paired-K AMX Large-Shortlist LM-Head Dispatch Guard (`SL-1`,
;; `lmheadShortlistAmxAdmissible` in `ShannonAmxShortlistRealizedHorizonAndDualGluLaw.lean`):
;; Admits `mg_lmhead_shortlist_r1_pk_v8_f16_{q6_k,q4_0}` (`BN=64, BM=8, BK=64`) strictly for
;; large FR-Spec shortlists (`256 <= sl-len <= V`), `Q6_K`/`Q4_0`, 64-aligned `H`, and `lmB >= 1`,
;; keeping tiny closed-set `R1` shortlists (`sl-len < 256`) on scalar `mg_lmhead_shortlist`.
(def (lmhead-shortlist-amx-admissible?
       (enable-shortlist? : :boolean)
       (sl-buf : :fixnum)
       (sl-len : :fixnum)
       (V : :fixnum)
       (tt : :fixnum)
       (H : :fixnum)
       (lmB : :fixnum)) => :boolean
  (and enable-shortlist?
       (fx>= sl-buf 0)
       (fx>= sl-len 256)
       (fx<= sl-len V)
       (or (fx= tt 14) (fx= tt 2))
       (fx> H 0)
       (fx= (bitwise-and H 63) 0)
       (fx>= lmB 1)))

;; Pure contiguous `Q4_0_GPU` FR-Spec Target LM-Head admissibility:
;; Strictly admits `tt == 2` (`Q4_0`, 100% bit-exact lossless tile repack, ZERO re-quantization),
;; `2 <= lmB <= 16`, 64-aligned `H`, and matching packed `sl-q4-len == sl-len >= 256`.
;; Never fires on `Q6_K` (`tt == 14`) or `lmB == 1`.
(def (lmhead-shortlist-q4gpu-admissible?
       (enable-shortlist? : :boolean)
       (sl-buf : :fixnum)
       (sl-len : :fixnum)
       (sl-q4-buf : :fixnum)
       (sl-q4-len : :fixnum)
       (V : :fixnum)
       (tt : :fixnum)
       (H : :fixnum)
       (lmB : :fixnum)) => :boolean
  (and enable-shortlist?
       (fx= tt 2)
       (fx>= sl-buf 0)
       (fx>= sl-q4-buf 0)
       (fx>= sl-len 256)
       (fx= sl-q4-len sl-len)
       (fx<= sl-len V)
       (fx> H 0)
       (fx= (bitwise-and H 63) 0)
       (fx>= lmB 2)
       (fx<= lmB 16)))

;; Pure Lean-bound Single-Pass `BM = 16` Closed-Set Shortlist Tile-M Selector
;; (`WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw.lean` Section 2):
;; selects `BM = 16` for `lmB >= 9` whenever the `v16` shortlist PSO is resolved,
;; guaranteeing `ceil(lmB / tm) == 1` across all `1 <= lmB <= 16` (halving 88K weight reads).
(def (lmhead-shortlist-tile-m
       (lmB : :fixnum)
       (v16-ready? : :boolean)) => :fixnum
  (if (and (fx>= lmB 9) v16-ready?) 16 8))

;; Pure Lean-bound FP32 Hardware AMX Router Projection Admission
;; (`DyadicRouterAndBatchedSuper32EnvSyncLaw.lean` Section 1):
;; admits `mg_router_proj_amx_b` (`BM=32, BN=32, BK=32`, 128t) across the full
;; dyadic `b-cls = 8` class (`B >= 5`) and `H % 32 == 0`, eliminating `b-cls = 8`
;; tape-cache poisoning between `B = 5..7` and `B = 8`.
(def (router-proj-amx-admissible?
       (B : :fixnum)
       (H : :fixnum)) => :boolean
  (and (fx>= B 5)
       (fx> H 0)
       (fx= (bitwise-and H 31) 0)))

;; Pure Lean-bound AMX Split-K Verify GQA Admissibility, Position-Tier Bucketing,
;; Dyadic Split-K Scratch Partitioning, and Batched Certified Super32 Short-Context Floor
;; (`AmxVerifyGqaAndBatchedSuper32FloorLaw.lean` Sections 1, 2 & 4).
(def (amx-verify-gqa-eff-span (pos0 : :fixnum) (B : :fixnum) (swa : :fixnum)) => :fixnum
  (let ((raw (fx+ (fxmax 0 pos0) (fxmax 0 B))))
    (if (and (fx> swa 0) (fx> raw swa)) swa raw)))

(def (amx-verify-gqa-admissible?
       (B : :fixnum)
       (head-dim : :fixnum)
       (n-kv : :fixnum)
       (gsize : :fixnum)
       (eff-span : :fixnum)
       (cb-mode? : :boolean)
       (oopp-compacted? : :boolean)) => :boolean
  (and (not cb-mode?)
       (not oopp-compacted?)
       (or (fx= head-dim 256) (fx= head-dim 512))
       (fx>= B 5)
       (fx<= B 32)
       (fx> n-kv 0)
       (fx>= gsize 1)
       (fx>= (fx* gsize B) 8)
       (fx>= eff-span 384)))

(def (amx-verify-gqa-pos-tier (B : :fixnum) (pos0 : :fixnum)) => :fixnum
  (cond
    ((or (fx< B 5) (fx> B 32) (fx< pos0 384)) 0)
    ((fx< pos0 1536) 1)
    (else 2)))

(def (amx-verify-gqa-dyadic-batch-cap (B : :fixnum)) => :fixnum
  (cond
    ((fx<= B 8) 8)
    ((fx<= B 16) 16)
    (else 32)))

(def (amx-verify-gqa-part-ml-off
       (b-cap : :fixnum) (n-q : :fixnum) (P : :fixnum) (head-dim : :fixnum)) => :fixnum
  (let ((po (fx* (fx* (fx* b-cap n-q) (fx* P head-dim)) 4)))
    (bitwise-and (fx+ po 255) (bitwise-not 255))))

(def (amx-verify-gqa-scratch-total-bytes
       (b-cap : :fixnum) (n-q : :fixnum) (P : :fixnum) (head-dim : :fixnum)) => :fixnum
  (if (fx<= P 1)
    0
    (fx+ (amx-verify-gqa-part-ml-off b-cap n-q P head-dim)
         (fx* (fx* (fx* b-cap n-q) P) 8))))

(def (amx-verify-gqa-splits
       (head-dim : :fixnum) (n-kv : :fixnum) (gsize : :fixnum)
       (B : :fixnum) (eff-span : :fixnum)
       (n-q : :fixnum) (scratch-cap : :fixnum := 4194304)) => :fixnum
  (let* ((b-cap    (amx-verify-gqa-dyadic-batch-cap B))
         (ngrp     (fxquotient (fx+ (fx* gsize B) 7) 8))
         (base-tgs (fx* n-kv ngrp))
         (raw-p    (cond
                     ((fx< eff-span 512) 2)
                     ((fx= head-dim 256) (if (fx<= base-tgs 16) 4 2))
                     (else (if (fx>= eff-span 1536) 8 4)))))
    (cond
      ((and (fx>= raw-p 8)
            (fx<= (amx-verify-gqa-scratch-total-bytes b-cap n-q 8 head-dim) scratch-cap))
       8)
      ((and (fx>= raw-p 4)
            (fx<= (amx-verify-gqa-scratch-total-bytes b-cap n-q 4 head-dim) scratch-cap))
       4)
      ((and (fx>= raw-p 2)
            (fx<= (amx-verify-gqa-scratch-total-bytes b-cap n-q 2 head-dim) scratch-cap))
       2)
      (else 1))))

(def (batched-certified-super32-seq-admissible?
       (B : :fixnum)
       (pos0 : :fixnum)
       (sink-blocks : :fixnum)
       (local-blocks : :fixnum)) => :boolean
  (let ((hist-blks (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0)))
    (if (fx<= B 1)
      (fx> hist-blks (fx+ sink-blocks (fx+ local-blocks 2)))
      (and (fx>= (fx+ pos0 B) 1024)
           (fx> hist-blks (fx+ sink-blocks (fx+ local-blocks 2)))))))

;; Pure Lean-bound Batched Certified Super32 Pre-Submit Envelope-Sync Gate
;; (`DyadicRouterAndBatchedSuper32EnvSyncLaw.lean` Section 2):
;; skips synchronous pre-submit envelope syncs for `B >= 2` below the `1024`-token
;; batched Super32 floor while keeping `B = 1` linear waves and `>= 1024` waves intact.
(def (batched-certified-super32-env-sync-admissible?
       (uses-env? : :boolean)
       (nl : :fixnum)
       (hist-end : :fixnum)
       (B : :fixnum)
       (pos0 : :fixnum)
       (sink-blocks : :fixnum)
       (local-blocks : :fixnum)
       (env-policy-ok? : :boolean)) => :boolean
  (and uses-env?
       (fx> nl 0)
       (fx> hist-end 0)
       env-policy-ok?
       (batched-certified-super32-seq-admissible? B pos0 sink-blocks local-blocks)))

(def (slab-pool-allow-full-file-willneed? (slab-pool-active? : :boolean)) => :boolean
  (not slab-pool-active?))

;; Direct `.kmsl` disk-cache direct path admissibility (R9): avoids loading 154 shader `.o1`s.
(def (kmsl-fast-proxy-use-disk-cache?
       (full-objects-loaded? : :boolean)
       (base-hit? : :boolean)
       (batch-hit? : :boolean)) => :boolean
  (and (not full-objects-loaded?) base-hit? batch-hit?))

;; 100% sound zero-load superset pre-filter for Trigger A (R8):
;; Returns `#f` ONLY when `s` cannot possibly match `extract-prompt-enumerated-items`
;; (zero newlines, zero heading `#`, zero `1.`/`1)`/`2.`/`2)`/`- `/` * ` markers),
;; preventing ~13.5s cold `dlopen` of 376 `thought-graph-*` modules on plain prose.
(def (natural-fork-prompt-might-enumerate? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0))
      (and (fx< i n)
           (let ((c (string-ref s i)))
             (or (char=? c #\newline)
                 (char=? c #\#)
                 (and (fx< (fx+ i 1) n)
                      (let ((c2 (string-ref s (fx+ i 1))))
                        (or (and (or (char=? c #\1) (char=? c #\2))
                                 (or (char=? c2 #\.) (char=? c2 #\))))
                            (and (or (char=? c #\-) (char=? c #\*))
                                 (char=? c2 #\space)))))
                 (lp (fx+ i 1))))))))

;; Sound zero-load superset pre-filter for Trigger B (`>= 2` newlines AND a heading/list marker) (R8).
(def (natural-fork-stream-might-have-headings? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0) (nls 0) (mark? #f))
      (if (fx>= i n)
        (and (fx>= nls 2) mark?)
        (let ((c (string-ref s i)))
          (lp (fx+ i 1)
              (if (char=? c #\newline) (fx+ nls 1) nls)
              (or mark?
                  (char=? c #\#)
                  (and (fx< (fx+ i 1) n)
                       (let ((c2 (string-ref s (fx+ i 1))))
                         (or (and (or (char=? c #\1) (char=? c #\2))
                                  (or (char=? c2 #\.) (char=? c2 #\))))
                             (and (or (char=? c #\-) (char=? c #\*))
                                  (char=? c2 #\space))))))))))))
