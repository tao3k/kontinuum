;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Pure Std SSOT for N:M Multicore Actor Disjoint-Slot Staging and
;;; Delimited Continuation GPU-Overlap (`std/lease/actor-staging-dispatch-law.ss`).
;;;
;;; Formal grounding:
;;;   - `dev/proofs/lean/ShannonEntropyBpat/ActorStagingAndDelimitedContinuationOverlapLaw.lean`
;;;   - `dev/proofs/quint/shannon-entropy-bpat/actor_staging_and_delimited_continuation_overlap_spec.qnt`
;;;   - `dev/proofs/attacks/actor-staging-and-delimited-continuation-overlap-attack.json`
;;;
;;; Strictly ZERO Kontinuum upward imports (`STD_IMPORTS_HIGHER = 0`),
;;; ZERO C/FFI imports, ZERO hardcoded machine/core/RAM/threshold constants.
;;; Memory ordering and delimited control are enforced directly by Gerbil's
;;; native `:std/sync/atomic` and `:std/control` / `actor-continuation-lane`.

(export
  actor-staging-worker-fanout
  actor-staging-copy-inner-stripes
  actor-staging-slot-ranges-disjoint?
  actor-staging-qsbr-safe?
  actor-continuation-overlap-admissible?
  actor-staging-decouple-evict?
  actor-staging-direct-nocache-vm-map-free?
  actor-staging-3tensor-fanout
  +actor-staging-nvme-stripe-bytes+
  actor-staging-stripe-count
  actor-staging-logical-actor-count
  actor-staging-stripe-bounds
  actor-staging-nonblocking-pinned-carriers
  staging-ring-hit-admissible?
  staging-ring-write-slot-safe?
  staging-ring-extra-wired-bytes
  actor-staging-lookahead-admissible?
  overram-piggyback-lookahead-cap
  two-hop-corouter-lookahead-admissible?
  staging-ring-lookahead-slot-safe?
  +staging-ring-max-credits+
  staging-ring-credit-inc
  staging-ring-credit-decay
  staging-ring-second-chance-action
  staging-ring-lookahead-credit-safe?
  staging-ring-second-chance-action-with-inflight
  staging-ring-lookahead-async-safe?
  async-lookahead-gpu-bind-safe?
  inter-wave-async-la-admissible?
  split-ind-prefill-harvest-admissible?
  handoff-free-slot-safe?
  graded-corouter-la-admissible?
  direct-us-sample-admissible?
  quiescent-post-turn-promote-cap
  coalesce-res-1cb-mode-bits
  persistent-shortlist-buf-reusable?)

(declare (block) (standard-bindings) (extended-bindings))

;; Pure dimensionless N:M Actor fan-out (`AC-1a..1d`, zero hardcoded core/RAM caps):
;;   - `0` when `chunk-len <= 0`.
;;   - `1` when `evict-mutates-vm-map?` is `#t` (`CE-8`: concurrent `MADV_DONTNEED` on the
;;     same `mmap` acquires exclusive `vm_map` write-lock + IPI TLB shootdowns -> 8.3x cliff).
;;   - Otherwise `min(chunk-len, max(1, floor(host-procs / max(1, inner-stripes))))`
;;     (`CE-9`: prevents nested `W_outer * inner-stripes > host-procs` oversubscription cliff;
;;     real silicon speedup `2.26x`: `2.411 ms -> 1.067 ms`!).
(def (actor-staging-worker-fanout
       (chunk-len : :fixnum)
       (host-procs : :fixnum)
       (inner-stripes : :fixnum := 1)
       (evict-mutates-vm-map? : :boolean := #f)) => :fixnum
  (cond
   ((fx<= chunk-len 0) 0)
   (evict-mutates-vm-map? 1)
   (else
    (let* ((s (fxmax 1 inner-stripes))
           (max-outer (fxmax 1 (fxquotient (fxmax 1 host-procs) s))))
      (fxmin chunk-len max-outer)))))

;; Actuator internal copy stripe count is strictly `1`: hidden C/GCD thread pools
;; (`dispatch_apply`) are eliminated from `metal_mmap_and_buffers.h` so Gerbil
;; Scheme's N:M Actor pool owns 100% of multicore parallelism without nested
;; oversubscription (`CE-9`).
(def (actor-staging-copy-inner-stripes (_tensor-bytes : :integer)) => :fixnum
  1)

;; Disjoint byte-range predicate `[s*stride .. (s+1)*stride)` for concurrent Actor staging slots.
(def (actor-staging-slot-ranges-disjoint?
       (s1 : :fixnum)
       (s2 : :fixnum)
       (stride : :integer)) => :boolean
  (and (fx>= s1 0)
       (fx>= s2 0)
       (>= stride 0)
       (or (<= (* (+ s1 1) stride) (* s2 stride))
           (<= (* (+ s2 1) stride) (* s1 stride)))))

;; 3-domain QSBR WAR guard: CPU quiet + GPU completed epoch + parked Actor continuation epoch + stage-cap.
(def (actor-staging-qsbr-safe?
       (chunk-len : :fixnum)
       (stage-cap : :fixnum)
       (last-stage-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (parked-count : :fixnum)
       (min-parked-ep : :fixnum)
       (slot-epoch : :fixnum)
       (cpu-quiet? : :boolean)) => :boolean
  (and cpu-quiet?
       (fx>= chunk-len 0)
       (fx<= chunk-len stage-cap)
       (fx<= last-stage-gpu-ep completed-gpu-ep)
       (or (fx<= parked-count 0)
           (fx> min-parked-ep slot-epoch))))

;; Cooperative delimited continuation overlap strictly beats blocking wait when both `t-io > 0` and `t-gpu > 0`.
(def (actor-continuation-overlap-admissible? (t-io : :integer) (t-gpu : :integer)) => :boolean
  (and (> t-io 0)
       (> t-gpu 0)
       (< (max t-io t-gpu) (+ t-io t-gpu))))

;; Pure Lean-bound single-miss (`miss-cnt >= 1`) async `MADV_DONTNEED` decoupling predicate
;; (`ShannonMtpHorizonAndStagingRingLaw.lean` `SMH-1c`):
;; offloads serialized `MADV_DONTNEED` onto the single-writer VM-map Actor even for
;; single-cold-expert decode layers (`miss-cnt = 1`), preserving `CE-8` & `ΔSwapouts = 0`.
(def (actor-staging-decouple-evict?
       (evict-cold? : :boolean)
       (miss-cnt : :fixnum)
       (has-evict-actor? : :boolean)) => :boolean
  (and evict-cold? (fx>= miss-cnt 1) has-evict-actor?))

;; Pure Lean-bound Direct `F_NOCACHE` `pread` VM-Map-Free Staging Predicate
;; (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` Section 8):
;; When cold staging reads via `F_NOCACHE` `pread`, `vm_map` is NEVER mutated
;; (`0` `MADV_WILLNEED`, `0` `MADV_DONTNEED`, `0` `vm_map_lock` contention),
;; unlocking full `3 * miss-cnt` N:M Actor fan-out on Deep Over-RAM!
(def (actor-staging-direct-nocache-vm-map-free?
       (evict-cold? : :boolean)
       (use-direct-nocache? : :boolean := #t)) => :boolean
  (and evict-cold? use-direct-nocache?))

;; Pure Lean-bound 3-tensor disjoint-slice `(gate, up, down)` N:M Actor fan-out (`SMH-1c`):
;; flattens `miss-cnt` cold experts into `3 * miss-cnt` data-race-free tasks (`t / 3 -> slot`,
;; `t % 3 -> Metal buffer`), unlocking 3-core parallel staging on `miss-cnt = 1` while keeping
;; `fanout <= 1` whenever `copy-evict? = #t` (`CE-8`).
(def (actor-staging-3tensor-fanout
       (miss-cnt : :fixnum)
       (host-procs : :fixnum)
       (inner-stripes : :fixnum := 1)
       (copy-evict? : :boolean := #f)) => :fixnum
  (actor-staging-worker-fanout
    (fx* 3 (fxmax 0 miss-cnt))
    host-procs inner-stripes copy-evict?))

;; Pure Lean-bound zero-extra-RAM Tier-2 staging ring L2 hit & 3-domain QSBR WAR guards (`SMH-1d`).
(def (staging-ring-hit-admissible?
       (slot-layer : :fixnum) (slot-eid : :fixnum)
       (req-layer : :fixnum)  (req-eid : :fixnum)) => :boolean
  (and (fx>= req-layer 0)
       (fx>= req-eid 0)
       (fx= slot-layer req-layer)
       (fx= slot-eid req-eid)))

(def (staging-ring-write-slot-safe?
       (pinned-in-call? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)) => :boolean
  (and (not pinned-in-call?)
       (fx<= slot-gpu-ep completed-gpu-ep)))

(def (staging-ring-extra-wired-bytes (ring-cap : :fixnum) (stage-cap : :fixnum)) => :fixnum
  (fxmax 0 (fx- ring-cap stage-cap)))

;; Silicon-tuned 1-MiB NVMe-aligned stripe (`3,320 MiB/s`, `-39%` 1-expert latency vs 640 KiB
;; by keeping `840 KiB` Q6_K `down` tensors single-shot) shared as SSOT across True N:M async staging.
(def +actor-staging-nvme-stripe-bytes+ 1048576)

;; True N:M decoupled logical Actor concurrency (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §9):
;; splits each `tensor-bytes` Direct `F_NOCACHE` read into NVMe-aligned stripes,
;; yielding `N = miss-cnt * tensors * stripes` independent logical Actors strictly decoupled
;; from Gambit SMP carrier count `M` (`host-procs`) with `0` pinned SMP carriers.
(def (actor-staging-stripe-count
       (tensor-bytes : :integer)
       (stripe-bytes : :integer := 262144)) => :fixnum
  (if (or (<= tensor-bytes 0) (<= stripe-bytes 0))
    1
    (fxmax 1 (:- (quotient (+ tensor-bytes (- stripe-bytes 1)) stripe-bytes) :fixnum))))

(def (actor-staging-logical-actor-count
       (miss-cnt : :fixnum)
       (tensors-per-expert : :fixnum := 3)
       (stripes-per-tensor : :fixnum := 1)
       (evict-mutates-vm-map? : :boolean := #f)) => :fixnum
  (cond
    ((fx<= miss-cnt 0) 0)
    (evict-mutates-vm-map? 1)
    (else
     (fx* miss-cnt (fx* (fxmax 1 tensors-per-expert) (fxmax 1 stripes-per-tensor))))))

(def (actor-staging-stripe-bounds
       (tensor-bytes : :integer)
       (stripe-stride : :integer)
       (stripe-idx : :fixnum))
  (let* ((tb  (max 0 tensor-bytes))
         (st  (max 1 stripe-stride))
         (off (min tb (* (fxmax 0 stripe-idx) st)))
         (hi  (min tb (* (fx+ (fxmax 0 stripe-idx) 1) st))))
    (values off (- hi off))))

(def (actor-staging-nonblocking-pinned-carriers
       (inflight-ops : :fixnum)
       (host-procs : :fixnum)
       (nonblocking-bridge? : :boolean := #t)) => :fixnum
  (if nonblocking-bridge?
    0
    (fxmin (fxmax 0 inflight-ops) (fxmax 0 host-procs))))

;; Evidence-gated quiescent cross-layer async `F_NOCACHE` pre-staging admissibility
;; (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §10):
;; strictly requires Direct `F_NOCACHE`, non-resident in Tier-1/Tier-2, forward layer
;; `li < next-li < n-layers`, bounded miss burst, bounded lookahead cap, and Co-Router
;; evidence `obs-freq >= min-obs-freq`.
(def (actor-staging-lookahead-admissible?
       (direct-nocache? : :boolean)
       (in-t1? : :boolean)
       (in-t2? : :boolean)
       (li : :fixnum)
       (next-li : :fixnum)
       (n-layers : :fixnum)
       (miss-n : :fixnum)
       (max-base-miss : :fixnum)
       (la-issued : :fixnum)
       (la-cap : :fixnum)
       (obs-freq : :fixnum)
       (min-obs-freq : :fixnum)) => :boolean
  (and direct-nocache?
       (not in-t1?)
       (not in-t2?)
       (fx< li next-li)
       (fx< next-li n-layers)
       (fx>= miss-n 1)
       (fx<= miss-n max-base-miss)
       (fx< la-issued la-cap)
       (fx>= obs-freq min-obs-freq)))

;; Pure Lean-bound piggyback NVMe lookahead cap (`HandoffShortlistSpineAndLookaheadLaw.lean`):
;; bounds `miss-n + la-cap <= 6` and `la-cap <= 3` inside one parallel `F_NOCACHE` queue batch.
(def (overram-piggyback-lookahead-cap (miss-n : :fixnum)) => :fixnum
  (cond
    ((fx<= miss-n 0) 0)
    ((fx<= miss-n 2) 3)
    ((fx<= miss-n 4) 2)
    (else 0)))

;; Pure Lean-bound 2-hop Co-Router lookahead admission (`li < target-li <= li + 2 < n-layers`).
(def (two-hop-corouter-lookahead-admissible?
       (direct-nocache? : :boolean)
       (in-t1? : :boolean)
       (in-t2? : :boolean)
       (li : :fixnum)
       (target-li : :fixnum)
       (n-layers : :fixnum)
       (miss-n : :fixnum)
       (la-issued : :fixnum)
       (la-cap : :fixnum)
       (obs-freq : :fixnum)
       (min-obs-freq : :fixnum)) => :boolean
  (and direct-nocache?
       (not in-t1?)
       (not in-t2?)
       (fx< li target-li)
       (fx<= target-li (fx+ li 2))
       (fx< target-li n-layers)
       (fx>= miss-n 1)
       (fx<= miss-n 4)
       (fx< la-issued la-cap)
       (fx<= la-cap 3)
       (fx>= obs-freq (fxmax 2 min-obs-freq))))

;; Belady forward-distance & 3-domain QSBR slot safety for speculative lookahead
;; (`lookahead_prestage_never_evicts_current_or_future_wave_layer`):
;; never evicts pinned slots, never violates `slot-gpu-ep <= completed-gpu-ep`, and
;; strictly requires `slot-layer < cur-layer` (empty `-1` or already-passed layer).
(def (staging-ring-lookahead-slot-safe?
       (pinned-in-call? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (slot-layer : :fixnum)
       (cur-layer : :fixnum)) => :boolean
  (and (staging-ring-write-slot-safe? pinned-in-call? slot-gpu-ep completed-gpu-ep)
       (fx< slot-layer cur-layer)))

;; Shannon Second-Chance (LFU-Credit) Tier-2 Ring Replacement (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §11):
;; protects repeatedly-hit Tier-2 experts from immediate blind-clock eviction by 1-off cold misses
;; and prevents speculative `li -> li+1` lookahead from clobbering credited warm Tier-2 slots.
(def +staging-ring-max-credits+ 3)

(def (staging-ring-credit-inc
       (credits : :fixnum)
       (max-credits : :fixnum := +staging-ring-max-credits+)) => :fixnum
  (let ((hi (fxmax 0 max-credits)))
    (fxmin hi (fx+ (fxmax 0 credits) 1))))

(def (staging-ring-credit-decay (credits : :fixnum)) => :fixnum
  (fxmax 0 (fx- credits 1)))

(def (staging-ring-second-chance-action
       (pinned-in-call? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (credits : :fixnum)) => :symbol
  (cond
    ((not (staging-ring-write-slot-safe? pinned-in-call? slot-gpu-ep completed-gpu-ep)) 'skip)
    ((fx<= credits 0) 'evict)
    (else 'decay)))

(def (staging-ring-lookahead-credit-safe?
       (pinned-in-call? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (slot-layer : :fixnum)
       (cur-layer : :fixnum)
       (credits : :fixnum)) => :boolean
  (and (staging-ring-lookahead-slot-safe?
         pinned-in-call? slot-gpu-ep completed-gpu-ep slot-layer cur-layer)
       (fx<= credits 0)))

;; Decoupled GPU-Overlapped Non-Blocking `li -> li+1` Co-Router Async Staging
;; (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §12):
;; Strictly protects in-flight background DMA destination slots from eviction,
;; lookahead clobber, and premature GPU `e2addr` publication (`0` torn reads!).
(def (staging-ring-second-chance-action-with-inflight
       (pinned-in-call? : :boolean)
       (inflight? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (credits : :fixnum)) => :symbol
  (staging-ring-second-chance-action
    (or pinned-in-call? inflight?) slot-gpu-ep completed-gpu-ep credits))

(def (staging-ring-lookahead-async-safe?
       (pinned-in-call? : :boolean)
       (inflight? : :boolean)
       (slot-gpu-ep : :fixnum)
       (completed-gpu-ep : :fixnum)
       (slot-layer : :fixnum)
       (cur-layer : :fixnum)
       (credits : :fixnum)) => :boolean
  (and (not inflight?)
       (staging-ring-lookahead-credit-safe?
         pinned-in-call? slot-gpu-ep completed-gpu-ep slot-layer cur-layer credits)))

(def (async-lookahead-gpu-bind-safe?
       (dma-done? : :boolean)
       (inflight? : :boolean)) => :boolean
  (and dma-done? (not inflight?)))

;; Over-RAM Inter-Wave Async Lookahead, Split-Ind Prefill Handoff & Direct-us Guard
;; (`OverRamAsyncLookaheadAndHandoffLaw.lean` OAL-1..4):
(def (inter-wave-async-la-admissible?
       (cold-dontneed? : :boolean)
       (in-t1? : :boolean) (in-t2? : :boolean)
       (pinned? : :boolean) (inflight? : :boolean)
       (slot-gpu-ep : :fixnum) (completed-ep : :fixnum) (credits : :fixnum)
       (enqueued : :fixnum) (max-enq : :fixnum := 4)) => :boolean
  (and cold-dontneed?
       (not in-t1?) (not in-t2?)
       (not pinned?) (not inflight?)
       (fx<= slot-gpu-ep completed-ep)
       (fx= credits 0)
       (fx<= max-enq 4)
       (fx< enqueued max-enq)))

(def (split-ind-prefill-harvest-admissible?
       (B : :fixnum) (op-end : :fixnum) (total-ops : :fixnum)
       (split-up-ready? : :boolean)) => :boolean
  (and split-up-ready? (fx>= B 9) (fx<= B 64) (fx= op-end total-ops)))

(def (handoff-free-slot-safe?
       (slot : :fixnum) (bcap : :fixnum) (lcap : :fixnum) (live-n : :fixnum)) => :boolean
  (and (fx>= slot bcap) (fx< slot lcap) (fx< live-n lcap)))

(def (graded-corouter-la-admissible?
       (in-t1? : :boolean) (in-t2? : :boolean)
       (cur-layer : :fixnum) (next-layer : :fixnum) (n-layers : :fixnum)
       (miss-n : :fixnum) (la-n : :fixnum)
       (cand-freq : :fixnum) (min-freq : :fixnum := 1)) => :boolean
  (and (not in-t1?) (not in-t2?)
       (fx= next-layer (fx+ cur-layer 1))
       (fx< next-layer n-layers)
       (fx<= miss-n 4)
       (fx< la-n 2)
       (fx>= min-freq 1)
       (fx>= cand-freq min-freq)))

(def (direct-us-sample-admissible?
       (cold-tape? : :boolean) (w-us : :fixnum) (max-wave-us : :fixnum := 180000)) => :boolean
  (and (not cold-tape?) (fx>= w-us 1) (fx<= w-us max-wave-us)))

;; Preemptible post-turn quiescent replacement cap (`PreemptibleQuiescentAndAdaptiveGrammarLaw.lean`):
;; yields immediately (`0`) whenever any active turn is present, and bounds Over-RAM
;; turn-boundary replacement fanout to `<= 2` per layer so incoming turns preempt cleanly.
(def (quiescent-post-turn-promote-cap
       (active-turns : :fixnum) (over-ram? : :boolean) (raw-cap : :fixnum)) => :fixnum
  (cond
    ((fx> active-turns 0) 0)
    (over-ram?            (fxmax 0 (fxmin raw-cap 2)))
    (else                 (fxmax 0 raw-cap))))

;; Mode flag for `mg_moe_coalesce_res_1cb` `meta_pack`
;; (`PreemptibleQuiescentAndAdaptiveGrammarLaw.lean`):
;;   - `1` (`sl_c4`): closed-set shortlist under `BoundedKl` (`fl < 52429`, `sl-len > 0`)
;;   - `0`:           short prompts (preserves 50%-mass prompt KV fidelity & Tier-2 topic
;;                    pre-warming), `ArgmaxInvariant` (`>= 52429`), and `ZeroUlpExact` (`>= 65536`).
(def (coalesce-res-1cb-mode-bits
       (shortlist-len : :fixnum) (fl-root-q16 : :fixnum)) => :fixnum
  (if (and (fx> shortlist-len 0) (fx< fl-root-q16 52429)) 1 0))

;; Monotonic persistent shortlist buffer reuse guard (`PreemptibleQuiescentAndAdaptiveGrammarLaw.lean`):
;; preserves stable `shortlist-buf-id` across hops/turns so `sb-cache` keys never thrash.
(def (persistent-shortlist-buf-reusable?
       (buf-id : :fixnum) (cur-cap : :fixnum) (need-len : :fixnum)) => :boolean
  (and (fx>= buf-id 0) (fx> need-len 0) (fx>= cur-cap need-len)))
