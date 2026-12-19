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
  natural-fork-stream-cursor-step
  natural-fork-order-lanes-by-stem-desc
  natural-fork-stratum-anchor-blocks
  mcone-wave-requires-lmhead?
  slot-prewarm-tier-plan
  natural-fork-spine-prefix-reusable?
  tape-handle-rebind-admissible?
  natural-fork-trigger-b-frontier-valid?
  spine-ledger-branch-lookup-admissible?
  spine-slab-spill-admissible?
  spine-slab-restore-admissible?
  natural-fork-update-tail-newlines
  natural-fork-trigger-b-join-separator
  spine-slab-topology-certify-zero-drift?
  spine-slab-topology-fingerprint-match?
  spine-slab-mt-anchor-spill-admissible?
  slot-prewarm-pruner-upgrade-needed?
  stratum-graph-cone-admissible?
  agent-shield-turns-projection-admissible?
  speculative-cold-suffix-min-n
  speculative-cold-suffix-wave-admissible?
  exact-pruner-wave-admissible?
  dense-pvm-live-profile
  spec-tree-topological-fast-path-admissible?
  stratum-turn-boundaries-admissible?
  stratum-turn-boundary-offset-valid?)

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

;; Stable descending-stem-length physical lane ordering for `M-Cone` waves:
;; places longer-stem lanes at lower physical lane indices `0, 1, ...` and
;; shorter-stem lanes at higher indices `..., W-2, W-1` so non-EOS completions
;; exit strictly right-to-left via trailing compaction (`gdn-m == #xFF`, ZERO
;; interior-gap `BankedGdnPool` tape misses while preserving `hole-id` output order).
(def (natural-fork-order-lanes-by-stem-desc (items : :list) len-fn) => :list
  (def (insert-desc it (acc : :list)) => :list
    (let ((li (:- (len-fn it) :fixnum)))
      (let lp ((xs acc :- :list) (rev-pfx '() :- :list))
        => :list
        (if (null? xs)
          (append (reverse rev-pfx) (list it))
          (let ((lh (:- (len-fn (car xs)) :fixnum)))
            (if (fx> li lh)
              (append (reverse rev-pfx) (cons it xs))
              (lp (cdr xs) (cons (car xs) rev-pfx))))))))
  (let lp ((rem items :- :list) (sorted '() :- :list))
    => :list
    (if (null? rem)
      sorted
      (lp (cdr rem) (insert-desc (car rem) sorted)))))

;; Law 25 `CS-1c` / `CS-1d` bounded multi-turn conversational stratum `Super32`
;; anchor block projector:
;;   - Retains prior turn boundary blocks strictly inside the surviving LCP
;;     prefix (`0 <= tok < prefix-toks`), pruning zombie anchors beyond a rewind;
;;   - Projects the active turn stratum `[prefix-toks, total-toks)` to its exact
;;     32-token `Super32` start & end blocks plus Sink Block `0`;
;;   - Returns a strictly ascending, duplicate-free list of block indices `b`
;;     satisfying `b * 32 < total-toks` and `(length res) <= max-anchors`.
(def (natural-fork-stratum-anchor-blocks
       (boundary-toks : :list)
       (prefix-toks : :fixnum)
       (total-toks : :fixnum)
       (max-anchors : :fixnum := 16)) => :list
  (def (insert-u (b : :fixnum) (xs : :list)) => :list
    (cond
      ((null? xs) (list b))
      ((fx< b (:- (car xs) :fixnum)) (cons b xs))
      ((fx= b (:- (car xs) :fixnum)) xs)
      (else (cons (car xs) (insert-u b (cdr xs))))))
  (def (take-tail-keeping-zero (xs : :list) (cap : :fixnum)) => :list
    (let ((n (length xs)))
      (cond
        ((fx<= n cap) xs)
        ((fx<= cap 1) (if (pair? xs) (list (car xs)) '()))
        (else
         (let* ((head0 (car xs))
                (rest  (cdr xs))
                (drop  (fxmax 0 (fx- (length rest) (fx- cap 1)))))
           (let lp ((r rest :- :list) (d drop :- :fixnum)) => :list
             (if (or (fx<= d 0) (null? r))
               (cons head0 r)
               (lp (cdr r) (fx- d 1)))))))))
  (if (or (fx<= total-toks 0) (fx<= max-anchors 0))
    '()
    (let* ((pfx   (fxmax 0 (fxmin prefix-toks total-toks)))
           (nblks (fx+ (fxquotient (fx- total-toks 1) 32) 1))
           (acc0  (list 0))
           (acc1  (let lp ((bs boundary-toks :- :list) (acc acc0 :- :list)) => :list
                    (if (null? bs)
                      acc
                      (let ((tk (car bs)))
                        (if (and (fixnum? tk) (fx>= (:- tk :fixnum) 0) (fx< (:- tk :fixnum) pfx))
                          (let ((blk (fxquotient (:- tk :fixnum) 32)))
                            (lp (cdr bs) (if (fx< blk nblks) (insert-u blk acc) acc)))
                          (lp (cdr bs) acc))))))
           (acc2  (if (fx< pfx total-toks)
                    (let ((sb (fxquotient pfx 32))
                          (eb (fxquotient (fx- total-toks 1) 32)))
                      (insert-u eb (insert-u sb acc1)))
                    acc1)))
      (take-tail-keeping-zero acc2 max-anchors))))

;; Pure SSOT `0-ULP` LM-Head skip predicate for continuous-batching `M-Cone` waves:
;; returns `#t` iff at least one active lane will consume an LM-Head token on this
;; wave (`min-rem-stem <= 1`, i.e. `pidx[b] + 1 >= slen[b]`); returns `#f` on pure
;; stem-prefill waves (`min-rem-stem >= 2`) where EVERY active lane discards `outs[b]`,
;; eliminating full-vocabulary LM-Head projections with strict `0-ULP` bit-exactness.
(def (mcone-wave-requires-lmhead?
       (active-count : :fixnum)
       (min-rem-stem : :fixnum)) => :boolean
  (and (fx> active-count 0)
       (fx<= min-rem-stem 1)))

;; Stratified compile-only prewarm tier selector (`'live-cold` | `'full-splitk` | `'noop`):
;;   - `'full-splitk`: quiescent `/warm` (`full-requested? = #t`) or post-upgrade
;;     (`upgraded? = #t`) when `active-turns == 0` and full templates are needed.
;;   - `'live-cold`: cold Turn 1 (`cache-empty? = #t`, `full-requested? = #f`),
;;     compiling ONLY live serving dyadic + `M-Cone` templates (`audit = #f`, no
;;     cold Split-K `1088/1536`, no unused recurrent `ro=0/1/2` spec templates).
;;   - `'noop`: cache already warm and no upgrade pending.
(def (slot-prewarm-tier-plan
       (full-requested? : :boolean)
       (active-turns : :fixnum)
       (full-done? : :boolean)
       (upgraded? : :boolean)
       (cache-empty? : :boolean)) => :symbol
  (cond
    ((and full-requested? (fx= active-turns 0) (or upgraded? (not full-done?) cache-empty?))
     'full-splitk)
    ((and upgraded? (fx= active-turns 0))
     'full-splitk)
    (cache-empty?
     'live-cold)
    (else 'noop)))

;; Constitutional Law 26 (`RC-1c`/`RC-1d`) fail-closed live stratum-spine reuse guard:
;; permits zero-reset LCP KV/GDN and stratum anchor reuse ONLY when slot IDs
;; and tenant/graph epochs match identically, `0 < lcp-len <= live-kv-len`,
;; and no pending eviction/invalidation is latched.
(def (natural-fork-spine-prefix-reusable?
       (req-slot : :fixnum)
       (live-slot : :fixnum)
       (req-epoch : :fixnum)
       (live-epoch : :fixnum)
       (lcp-len : :fixnum)
       (live-kv-len : :fixnum)
       (evict-pending? : :boolean)) => :boolean
  (and (fx> req-slot 0)
       (fx= req-slot live-slot)
       (fx>= req-epoch 0)
       (fx= req-epoch live-epoch)
       (fx> lcp-len 0)
       (fx<= lcp-len live-kv-len)
       (not evict-pending?)))

;; Pure SSOT `0-ULP` bijective handle-rebind admissibility guard (`SAC-23`) for
;; O(1) `stage-slot = 0 -> 1` compiled tape-template cloning:
;; requires positive dispatch count, complete 256B-record backing buffer,
;; valid non-negative pairwise-disjoint `(tok0, tok1, plan0, plan1)` handles,
;; and either absent OOPP pair (`oopp0 < 0 && oopp1 < 0`) or a disjoint pair.
(def (tape-handle-rebind-admissible?
       (n-dispatches : :fixnum)
       (tape-bytes : :fixnum)
       (tok0 : :fixnum)
       (tok1 : :fixnum)
       (plan0 : :fixnum)
       (plan1 : :fixnum)
       (oopp0 : :fixnum)
       (oopp1 : :fixnum)) => :boolean
  (let ((oopp-ok?
          (or (and (fx< oopp0 0) (fx< oopp1 0))
              (and (fx>= oopp0 0) (fx>= oopp1 0)
                   (not (fx= oopp0 oopp1))
                   (not (fx= oopp0 tok0)) (not (fx= oopp0 tok1))
                   (not (fx= oopp0 plan0)) (not (fx= oopp0 plan1))
                   (not (fx= oopp1 tok0)) (not (fx= oopp1 tok1))
                   (not (fx= oopp1 plan0)) (not (fx= oopp1 plan1))))))
    (and (fx> n-dispatches 0)
         (fx>= tape-bytes (fx* n-dispatches 256))
         (fx>= tok0 0) (fx>= tok1 0) (not (fx= tok0 tok1))
         (fx>= plan0 0) (fx>= plan1 0) (not (fx= plan0 plan1))
         (not (fx= tok0 plan0)) (not (fx= tok0 plan1))
         (not (fx= tok1 plan0)) (not (fx= tok1 plan1))
         oopp-ok?)))

;; Pure SSOT `Trigger-B` mid-stream natural-fork frontier-commit guard (`SAC-24`):
;; requires latched ready state, `W >= 2` outline headings, valid non-EOS last
;; emitted uncommitted frontier token, `>= 48` remaining tokens, and `>= 1`
;; observed `B = 1` token.
(def (natural-fork-trigger-b-frontier-valid?
       (ready? : :boolean)
       (headings-count : :fixnum)
       (last-tok : :fixnum)
       (is-eos? : :boolean)
       (rem-toks : :fixnum)
       (observed-count : :fixnum)) => :boolean
  (and ready?
       (fx>= headings-count 2)
       (fx>= last-tok 0)
       (not is-eos?)
       (fx>= rem-toks 48)
       (fx> observed-count 0)))

;; Constitutional Law 26 (`RC-1c`/`RC-1d`, `SAC-25`) live multi-branch Host-RAM
;; stratum-spine slab ledger lookup guard (stateless OpenAI wire projection onto
;; `0 B`-GPU EMUU-KV slabs): admits branch LCP reuse ONLY within identical
;; `(slot, epoch)` scope with valid positive `entry-lcp <= total-toks`, zero
;; pending eviction, and bounded branch table occupancy `0 <= active <= max`.
(def (spine-ledger-branch-lookup-admissible?
       (req-slot : :fixnum)
       (entry-slot : :fixnum)
       (req-epoch : :fixnum)
       (entry-epoch : :fixnum)
       (entry-lcp : :fixnum)
       (total-toks : :fixnum)
       (evict-pending? : :boolean)
       (max-branches : :fixnum)
       (active-branches : :fixnum)) => :boolean
  (and (natural-fork-spine-prefix-reusable?
         req-slot entry-slot req-epoch entry-epoch entry-lcp total-toks evict-pending?)
       (fx> max-branches 0)
       (fx>= active-branches 0)
       (fx<= active-branches max-branches)))

;; Constitutional Law 26/27 (`SAC-28a`) GPU-zero Host-RAM branch-divergence KV+GDN
;; spine-slab spill admission guard (Maxwell's Demon):
;;   - Spills ONLY under nominal host pressure (`0` swap pressure), uncompacted live KV,
;;     zero pending eviction, substantial branch length (`>= min-toks`) and divergence
;;     (`live-kv-len - live-lcp >= min-diverge`), so linear continuations & short prompts
;;     incur `0.00 ms` spill overhead.
;;   - Rejects recurrent GDN post-decode spills when `eph-tail > 0` (e.g. stripped
;;     ephemeral `<think>` blocks baked into non-rewindable GDN state, `[RED-NEG 97]`).
;;   - Enforces strict bounded single-slab and total Host-RAM byte caps (`0 B` GPU).
(def (spine-slab-spill-admissible?
       (nominal? : :boolean)
       (live-ok? : :boolean)
       (oopp-compacted? : :boolean)
       (evict-pending? : :boolean)
       (has-recur? : :boolean)
       (eph-tail : :fixnum)
       (live-kv-len : :fixnum)
       (live-lcp : :fixnum)
       (slab-bytes : :integer)
       (max-single-slab-bytes : :integer)
       (max-total-host-bytes : :integer)
       (min-toks : :fixnum)
       (min-diverge : :fixnum)) => :boolean
  (and nominal?
       live-ok?
       (not oopp-compacted?)
       (not evict-pending?)
       (or (not has-recur?) (fx= eph-tail 0))
       (fx> min-toks 0)
       (fx> min-diverge 0)
       (fx>= live-kv-len min-toks)
       (fx>= live-lcp 0)
       (fx>= (fx- live-kv-len live-lcp) min-diverge)
       (> slab-bytes 0)
       (> max-single-slab-bytes 0)
       (<= slab-bytes max-single-slab-bytes)
       (<= max-single-slab-bytes max-total-host-bytes)))

;; Constitutional Law 26/27 (`SAC-28b`) fail-closed Host-RAM KV+GDN slab restore guard:
;;   - Strict `(slot, epoch)` scope isolation (`cross-scope-hits == 0` always) & zero
;;     pending eviction.
;;   - Maxwell's Demon gain guard: `lcp-len >= min-restore-toks`, `lcp-len > live-reuse-len`,
;;     and `lcp-len < total-toks` (leaves >= 1 frontier token).
;;   - Exact `0-ULP` recurrence/SWA safety (`[RED-NEG 97]`, `ZP-1c`): recurrent GDN models
;;     (`has-recur? = #t`) require exact prefix match `lcp-len == slab-len`; non-recurrent
;;     models permit rewind `lcp-len <= slab-len` ONLY when `rewindable? = #t` (all layers
;;     captured from origin `sp-st == 0`).
(def (spine-slab-restore-admissible?
       (req-slot : :fixnum)
       (entry-slot : :fixnum)
       (req-epoch : :fixnum)
       (entry-epoch : :fixnum)
       (evict-pending? : :boolean)
       (has-recur? : :boolean)
       (rewindable? : :boolean)
       (slab-len : :fixnum)
       (lcp-len : :fixnum)
       (live-reuse-len : :fixnum)
       (total-toks : :fixnum)
       (min-restore-toks : :fixnum)) => :boolean
  (and (natural-fork-spine-prefix-reusable?
         req-slot entry-slot req-epoch entry-epoch lcp-len total-toks evict-pending?)
       (fx> min-restore-toks 0)
       (fx>= lcp-len min-restore-toks)
       (fx> lcp-len live-reuse-len)
       (fx< lcp-len total-toks)
       (fx> slab-len 0)
       (fx<= lcp-len slab-len)
       (or (fx= lcp-len slab-len)
           (and (not has-recur?) rewindable?))))

;; Pure SSOT `Trigger-B` trailing-newline state update & paragraph join separator (`SAC-29`):
;; eliminates redundant `\n\n\n\n` breaks when the `B = 1` outline already ended in `\n\n`.
(def (natural-fork-update-tail-newlines (cur-nl : :fixnum) (piece : :string)) => :fixnum
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum) (nl (fxmax 0 (fxmin 2 cur-nl)) :- :fixnum)) => :fixnum
      (if (fx>= i n)
        nl
        (let ((ch (string-ref piece i)))
          (cond
            ((char=? ch #\newline) (lp (fx+ i 1) (fxmin 2 (fx+ nl 1))))
            ((char=? ch #\return)  (lp (fx+ i 1) nl))
            (else                  (lp (fx+ i 1) 0))))))))

(def (natural-fork-trigger-b-join-separator (tail-nl-count : :fixnum)) => :string
  (cond
    ((fx>= tail-nl-count 2) "")
    ((fx= tail-nl-count 1)  "\n")
    (else                   "\n\n")))

;; Constitutional Law 28 (`TC-1a`, `SAC-31a`): Hardware-topology-certified exact
;; `0-byte` drift gate for live Host-RAM `"EMKV2"` KV+GDN slabs (`0` hardcoded heads):
;; admits capture ONLY when exact live-topology bytes match observed bundle bytes
;; with literally `0` byte drift, at least one attention layer is present, and
;; recurrent state bytes strictly agree with `has-recur?`.
(def (spine-slab-topology-certify-zero-drift?
       (exact-topo-bytes : :integer)
       (observed-bundle-bytes : :integer)
       (n-global : :fixnum)
       (n-swa : :fixnum)
       (recur-fixed-bytes : :integer)
       (has-recur? : :boolean)) => :boolean
  (and (> exact-topo-bytes 0)
       (= exact-topo-bytes observed-bundle-bytes)
       (fx>= n-global 0)
       (fx>= n-swa 0)
       (fx> (fx+ n-global n-swa) 0)
       (if has-recur?
         (> recur-fixed-bytes 0)
         (= recur-fixed-bytes 0))))

;; Constitutional Law 28 (`SAC-31b`): Fail-closed live hardware-topology
;; fingerprint fence on Host-RAM slab restore (`0` cross-topology mount bleed).
(def (spine-slab-topology-fingerprint-match?
       (slab-ng : :fixnum)
       (live-ng : :fixnum)
       (slab-ns : :fixnum)
       (live-ns : :fixnum)
       (slab-rec-b : :integer)
       (live-rec-b : :integer)
       (slab-gbpt : :integer)
       (live-gbpt : :integer)
       (slab-sbpt : :integer)
       (live-sbpt : :integer)) => :boolean
  (and (fx= slab-ng live-ng)
       (fx= slab-ns live-ns)
       (fx> (fx+ live-ng live-ns) 0)
       (= slab-rec-b live-rec-b)
       (= slab-gbpt live-gbpt)
       (= slab-sbpt live-sbpt)))

;; Constitutional Law 26/27/28 (`SAC-32`): Maxwell's Demon pre-ephemeral (`mt-anchor`)
;; Host-RAM spill admission guard for recurrent GDN models (`has-recur? = #t, eph-tail > 0`).
;; Admits restoring `mt-slot` (captured before stripped `<think>` tail) and spilling
;; `[0..mt-len)` KV + 24x GDN ONLY when:
;;   - `best-live-reuse == 0` (guaranteed branch reset; NEVER disturbs reusable live state),
;;   - `mt-pf-toks` is an exact prefix of intact uncompacted `live-toks` (`kv-prefix-intact?`),
;;   - substantial branch length (`mt-len >= min-toks`) & divergence (`mt-len - mt-lcp >= min-diverge`),
;;   - nominal host pressure, zero pending eviction, and bounded Host-RAM byte caps (`0 B` GPU).
(def (spine-slab-mt-anchor-spill-admissible?
       (nominal? : :boolean)
       (live-ok? : :boolean)
       (oopp-compacted? : :boolean)
       (evict-pending? : :boolean)
       (has-recur? : :boolean)
       (eph-tail : :fixnum)
       (mt-slot-valid? : :boolean)
       (best-live-reuse : :fixnum)
       (mt-is-live-prefix? : :boolean)
       (kv-prefix-intact? : :boolean)
       (mt-len : :fixnum)
       (live-kv-len : :fixnum)
       (mt-lcp : :fixnum)
       (slab-bytes : :integer)
       (max-single-slab-bytes : :integer)
       (max-total-host-bytes : :integer)
       (min-toks : :fixnum)
       (min-diverge : :fixnum)) => :boolean
  (and has-recur?
       (fx> eph-tail 0)
       mt-slot-valid?
       (fx= best-live-reuse 0)
       mt-is-live-prefix?
       kv-prefix-intact?
       (fx<= mt-len live-kv-len)
       (spine-slab-spill-admissible?
         nominal? live-ok? oopp-compacted? evict-pending? #t 0
         mt-len mt-lcp slab-bytes
         max-single-slab-bytes max-total-host-bytes
         min-toks min-diverge)))

;; Pure SSOT quiescent post-turn pruner body-only (`0..(nops-1)`) prewarm guard (`SAC-33`):
;; compiles missing `0..(nops-1)` templates (including recurrent `save-r = #t` verify
;; classes) ONCE on quiescent idle (`active-turns == 0`) ONLY when the Q6_K pruner
;; activated and body-only templates are absent — adding `0 ms` when already cached.
(def (slot-prewarm-pruner-upgrade-needed?
       (active-turns : :fixnum)
       (pruner-enabled? : :boolean)
       (has-body-only-cache? : :boolean)) => :boolean
  (and (fx= active-turns 0)
       pruner-enabled?
       (not has-body-only-cache?)))

;; Constitutional Law 25/26 (`SAC-35`): Fail-closed live non-prefix `context_graph`
;; C4 causal-cone & DReD transitive-defeat admissibility guard (`0%` DReD bleed).
;; Admits live execution ONLY when node count is bounded, the graph is acyclic
;; with zero missing references, at least one surviving stratum node remains in
;; the focus cone, and literally zero defeated nodes survive (`defeated-in-cone == 0`).
(def (stratum-graph-cone-admissible?
       (node-count : :fixnum)
       (max-nodes : :fixnum)
       (cycle-detected? : :boolean)
       (missing-ref? : :boolean)
       (surviving-count : :fixnum)
       (defeated-in-cone : :fixnum)) => :boolean
  (and (fx> max-nodes 0)
       (fx> node-count 0)
       (fx<= node-count max-nodes)
       (not cycle-detected?)
       (not missing-ref?)
       (fx> surviving-count 0)
       (fx<= surviving-count node-count)
       (fx= defeated-in-cone 0)))

;; Constitutional Law 25 (`SAC-36`): Fail-closed live C4 Agent Compaction &
;; Volatile-Header Shield turns-wire projection guard (`0` lost prompts, bounded
;; immutable spine prefix length `0 <= spine-char-len <= out-char-len`).
(def (agent-shield-turns-projection-admissible?
       (shield-enabled? : :boolean)
       (in-msg-count : :fixnum)
       (out-char-len : :fixnum)
       (spine-char-len : :fixnum)
       (volatile-relocated : :fixnum)
       (late-sys-relocated : :fixnum)) => :boolean
  (and shield-enabled?
       (fx> in-msg-count 0)
       (fx> out-char-len 0)
       (fx>= spine-char-len 0)
       (fx<= spine-char-len out-char-len)
       (fx>= volatile-relocated 0)
       (fx>= late-sys-relocated 0)))

;; Constitutional `54.02` Maxwell's Demon Cold-Suffix Floor (`SAC-37`):
;; On a cold stream (`hits == 0`), recurrent GDN (`has-rec?`) and routed MoE
;; (`has-moe?`) models pay elevated replay / coupon-collector wave cost (`tau >= 2.0x`),
;; so cold suffix anchors start at `max(smin, 4)` (matching native MTP) and jump
;; immediately to `6`-gram lockout on the FIRST cold miss (`streak >= 1`), while
;; proven verbatim repetition (`hits > 0`) drops straight back to `smin`.
(def (speculative-cold-suffix-min-n
       (smin : :fixnum)
       (smax : :fixnum)
       (has-mtp? : :boolean)
       (has-rec? : :boolean)
       (has-moe? : :boolean)
       (hits : :fixnum)
       (streak : :fixnum)) => :fixnum
  (let* ((lo   (fxmax 1 smin))
         (hi   (fxmax lo smax))
         (st   (fxmax 0 streak))
         (cold? (fx<= hits 0))
         (heavy? (or has-rec? has-moe?))
         (base (cond
                 ((or has-mtp? (and cold? heavy?)) (fxmax lo 4))
                 (cold?                            (fxmax lo 3))
                 (else                             lo))))
    (if (and cold? (or (and heavy? (fx>= st 1)) (fx>= st 2)))
      (fxmin hi (fxmax 6 (fx+ base (fx* 2 st))))
      (fxmin hi (fx+ base st)))))

;; Constitutional `54.02` Shannon Predictive Entropy & Maxwell's Demon Cold-Probe
;; Gate (`SAC-38`): eliminates negative-ROI cold speculative suffix probes on
;; high-surprisal prose (`live-h-mbits > 2500`, i.e., `> 2.50 bits`) or when
;; recurrent/MoE observed relative wave cost exceeds `2.40x` (`obs-tau-milli > 2400`),
;; while unconditionally preserving `B <= 1`, hot verbatim streaks (`hits > 0`),
;; and strong `>= 6`-gram verbatim anchors.
(def (speculative-cold-suffix-wave-admissible?
       (cand-width : :fixnum)
       (match-len : :fixnum)
       (has-rec? : :boolean)
       (has-moe? : :boolean)
       (hits : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (obs-tau-milli : :fixnum)) => :boolean
  (cond
    ((or (fx<= cand-width 1) (fx> hits 0) (fx>= match-len 6))
     #t)
    ((and live-h-valid? (fx> live-h-mbits 2500))
     #f)
    ((and (or has-rec? has-moe?) (fx> obs-tau-milli 2400))
     #f)
    (else #t)))

;; Constitutional `54.02` Exact Bitplane LM-Head Pruner Wave-Shape Guard (`SAC-39`):
;; restricts `WaveActuator.` `.submit-op-range!` interception strictly to `B == 1`
;; (eliminating the `B >= 2` 2-CB split and speculative survivor explosion where
;; `survivors` jumps from `~29` to `> 17,000` on routed MoE verify-tree waves).
(def (exact-pruner-wave-admissible?
       (pruner-ready? : :boolean)
       (run-lmhead? : :boolean)
       (at-graph-end? : :boolean)
       (batch-b : :fixnum)
       (shortlist-active? : :boolean)) => :boolean
  (and pruner-ready?
       run-lmhead?
       at-graph-end?
       (fx= batch-b 1)
       (not shortlist-active?)))

;; Constitutional `54.02` Dense Live Persistent-Megakernel Profile Selector (`SAC-40`):
;; mandates `'direct-proj` (`4,096 B` SRAM direct-grid + wide `B in [3..64]`
;; barrier-free `RMSNorm + Tri-Proj QKV`) on dense `Q4_0_GPU` stacks, prohibiting
;; `'full-pvm` auto-attachment that regresses dense `B = 1` latency.
(def (dense-pvm-live-profile
       (q4gpu-attached? : :boolean)
       (has-moe? : :boolean)) => :symbol
  (if (and q4gpu-attached? (not has-moe?))
    'direct-proj
    'disabled))

;; Constitutional `54.02` Topological Spec-Tree Fast-Path Gate (`SAC-41`):
;; admits O(n) single-pass bitmask ancestor & retraction-cone certification
;; (proved bit-for-bit equivalent to `:gerbil-ascent` Semi-Naive Datalog in
;; `LiveServingDecodeEfficiencySafety.lean`) strictly when `1 <= n <= 64`,
;; `parents[0] == -1`, every `i in [1..n-1]` satisfies `0 <= parents[i] < i`,
;; and every retracted seed lies in `[0..n-1]`. Any cyclic, forward-edge, or
;; malformed graph fails closed to full `:gerbil-ascent` Datalog.
(def (spec-tree-topological-fast-path-admissible?
       (n-nodes : :fixnum)
       (root-parent : :fixnum)
       (all-parents-backward? : :boolean)
       (all-retracted-in-range? : :boolean)) => :boolean
  (and (fx>= n-nodes 1)
       (fx<= n-nodes 64)
       (fx= root-parent -1)
       all-parents-backward?
       all-retracted-in-range?))

;; Constitutional Law 25/26 Stratum-Turn Boundary Extraction Gate (`SAC-42`):
;; enables exact cumulative-turn LCP stratum boundary extraction for
;; `CertifiedSuper32` hardware `anchor_mask` projection strictly when a wire
;; payload contains `>= 2` strata, `total-toks > 1`, and `1 <= max-anchors <= 64`.
(def (stratum-turn-boundaries-admissible?
       (n-turns : :fixnum)
       (total-toks : :fixnum)
       (max-anchors : :fixnum)) => :boolean
  (and (fx>= n-turns 2)
       (fx> total-toks 1)
       (fx>= max-anchors 1)
       (fx<= max-anchors 64)))

;; Constitutional Law 25/26 Stratum-Turn Interior Offset Guard (`SAC-43`):
;; enforces strictly interior, strictly monotonic, capacity-bounded stratum
;; boundary offsets (`0 < tok-off`, `prev-off < tok-off < total-toks`,
;; `emitted-count < max-anchors`) so zero out-of-range or zombie anchors enter
;; Host-RAM spine ledgers or `CertifiedSuper32` `anchor_mask`.
(def (stratum-turn-boundary-offset-valid?
       (tok-off : :fixnum)
       (prev-off : :fixnum)
       (total-toks : :fixnum)
       (emitted-count : :fixnum)
       (max-anchors : :fixnum)) => :boolean
  (and (fx> tok-off 0)
       (fx> tok-off prev-off)
       (fx< tok-off total-toks)
       (fx>= emitted-count 0)
       (fx< emitted-count max-anchors)))
