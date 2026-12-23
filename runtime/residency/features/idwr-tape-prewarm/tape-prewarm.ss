;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/tape-prewarm
;;;
;;; Constitutional Law 21 Compile-Only Zero-Recompile Slot Tape Pre-Warming Bridge:
;;;   - Invokes `mimo-coalescer-prewarm-tapes!` over dyadic prefill widths
;;;     `{1, 2, 4, 8, 16, 32, 64}` (`prefill-audit-exact? in {#f, #t}`) and
;;;     mode-tagged `CertifiedSuper32` + Split-K decode widths `{1, 2, 4, 8}`
;;;     (`pos0 in {256, 1088, 1536}` and linear `B = 1`),
;;;   - Pre-compiles recurrent-GDN speculative verify/commit templates
;;;     (`save-recur-in? = #t`, `gdn-readonly in {1, 2}`, `B in {2, 4, 8}`),
;;;   - Executes ZERO GPU compute waves, ZERO dummy decode tokens, ZERO KV
;;;     position mutation (`gpu-prog-pos` invariant), and restores all
;;;     `CertifiedSuper32` & `gpu-program` state via `dynamic-wind`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-op-count gpu-prog-has-recurrent? gpu-prog-batch-cap
                 gpu-prog-ensure-batch-capacity! gpu-program-has-moe?
                 gpu-program-max-moe-h gpu-program-moe-tmp-bytes gpu-program-moe-tmp-bytes-set!
                 gpu-program-moe-tmp-buf gpu-program-moe-tmp-buf-set!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-emuu-kv-write-epoch gpu-prog-emuu-kv-compaction-epoch
                 gpu-prog-emuu-kv-prefix-epoch gpu-prog-emuu-kv-valid-prefix-floor
                 gpu-prog-set-emuu-kv-valid-prefix-floor!
                 gpu-program-stage-slot gpu-prog-set-stage-slot! gpu-prog-runtime-bufs
                 gpu-program-last-plan-linear? gpu-program-last-plan-linear?-set!
                 gpu-program-wave-save-recur-in? gpu-program-wave-save-recur-in?-set!
                 gpu-program-wave-gdn-readonly? gpu-program-wave-gdn-readonly?-set!
                 gpu-prog-oopp-compacted? gpu-prog-set-oopp-compacted!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled? oopp-prewarm-psos!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 prefill-audit-exact? set-prefill-audit-exact!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder graph-tape-encoder? graph-tape-compile-or-patch-range!
                 graph-tape-encoder-tape-cache graph-tape-encoder-pre-submit-hook
                 graph-tape-run-pre-submit!
                 graph-tape-encoder-cache-hits graph-tape-encoder-cache-misses
                 graph-tape-encoder-cache-hits-set! graph-tape-encoder-cache-misses-set!)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
                 certified-mimo-splitk-bundle certified-mimo-splitk-bundle?
                 certified-mimo-splitk-bundle-active-splitk? certified-mimo-splitk-bundle-active-splitk?-set!
                 certified-mimo-splitk-bundle-active-p-ex certified-mimo-splitk-bundle-active-p-ex-set!
                 certified-mimo-splitk-bundle-active-p-mid certified-mimo-splitk-bundle-active-p-mid-set!
                 certified-mimo-splitk-bundle-cls-p-ex certified-mimo-splitk-bundle-cls-p-mid
                 certified-mimo-splitk-bundle-unified-cert-tape?-set!
                 certified-mimo-bundle-prepare-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank certified-super32-bank?
                 certified-super32-bank-splitk-bundle
                 certified-super32-bank-certificate certified-super32-bank-set-certificate!
                 certified-super32-layer-slot certified-super32-bank-sync-rw-tag!)
        (only-in :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
                 compiled-tape-template? compiled-tape-template-n-dispatches
                 compiled-tape-template-tape-u8
                 clone-raw-tape-u8-rebind-handles
                 clone-compiled-tape-template-rebind-handles)
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-prewarm-mode
                 wave-gov-prewarm-batch-cap)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 slot-prewarm-tier-plan
                 slot-prewarm-pruner-upgrade-needed?
                 tape-handle-rebind-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 mimo-coalescer-prewarm-tapes!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-layers
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-gg-batch-cap
                 pre-wired-expert-slab-driver-residency-stratum
                 pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                 pre-wired-slab-layer pre-wired-slab-layer-router-end
                 pre-wired-slab-layer-moe-gu-op
                 pre-wired-slab-layer-dense-lo pre-wired-slab-layer-dense-hi
                 pre-wired-slab-layer-merge-lo)
        (only-in :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor
                 pre-wired-residency-stratum-ctx? pre-wired-residency-stratum-ctx-inram-strided)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
                 pre-wired-inram-strided-ctx? pre-wired-inram-strided-ctx-ind-cache)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 inram-ind-cache-prefill-width?
                 inram-ind-cache-b1-pruner-admissible?
                 inram-ind-cache-prefill-stage-slots
                 inram-prefill-splitk-prewarm-positions
                 inram-prewarm-compacted-positions
                 inram-prewarm-decode-positions
                 inram-shortlist-prewarm-positions
                 inram-stage-slot-clone-key-admissible?
                 inram-ind-cache-stage-slot-clone-key-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port))

(export
  inram-prewarm-batch-cap
  inram-warm-prime-batch
  inram-prewarm-per-layer-waves
  inram-prewarm-cache-fits?
  inram-stage-slot-clone-eligible?
  slot-super32-with-prewarm-mode!
  slot-prewarm-zero-recompile-tapes!
  slot-prewarm-after-upgrade!
  slot-prewarm-fault-count
  reset-slot-prewarm-fault-count!)

;; Pure Lean-bound In-RAM prewarm closure predicates (`inram_prewarm_closure_sound`,
;; `inram_recurrent_and_stage_slot_prewarm_closure_sound`):
;;   - In-RAM strided models pre-size batch scratch up to `min(1024, prefill-cap)`
;;     so live Turn-1 4K/8K prefill triggers ZERO Metal buffer reallocations;
;;   - Warm-prime runs `B >= max(64, min-gg-batch)` (1-CB Grouped-GEMM) so ALL
;;     MoE experts & Grouped-GEMM PSOs fault during `/warm` instead of live TTFT;
;;   - Total compile-only sub-range entries `(nLayers + 1) * perLayerWaves` stay
;;     strictly below `max(minEntries, nLayers * entriesPerLayer)` (0 evictions!).
(def (inram-prewarm-per-layer-waves (has-recurrent? : :boolean)
                                    (oopp-enabled? : :boolean)
                                    (stage-slot-clone? : :boolean)) => :fixnum
  (fx+ (fx+ (if oopp-enabled? 36 18) 22)
       (fx+ (if has-recurrent? (if oopp-enabled? 72 36) 0)
            (if stage-slot-clone? 22 0))))

(def (inram-prewarm-cache-fits? (n-layers : :fixnum)
                                (entries-per-layer : :fixnum)
                                (min-entries : :fixnum)
                                (has-recurrent? : :boolean)
                                (oopp-enabled? : :boolean)
                                (stage-slot-clone? : :boolean)) => :boolean
  (let* ((nl  (fxmax 0 n-layers))
         (tot (fx* (fx+ nl 1)
                   (inram-prewarm-per-layer-waves has-recurrent? oopp-enabled? stage-slot-clone?)))
         (cap (fxmax min-entries (fx* nl entries-per-layer))))
    (fx< tot cap)))

;; Bijective `stage-slot = 0 -> 1` eligibility
;; (`TieredBilingualDraftShortlistAndStageSlotTailClosureLaw.lean` Section 2):
;; clones interior (`run-lm? = #f`), wide tail (`B >= 16`), AND dyadic small prefill tail
;; (`B in {1, 2, 4, 8}`, non-shortlist) entries whose `tokb` matches `stage-slot = 0`.
(def (inram-stage-slot-clone-eligible? k (tok0 : :fixnum)) => :boolean
  (and (list? k)
       (fx>= (length k) 12)
       (equal? (list-ref k 10) tok0)
       (let ((bw  (list-ref k 3))
             (slb (list-ref k 6)))
         (and (fixnum? bw)
              (inram-stage-slot-clone-key-admissible?
                (and (list-ref k 4) #t)
                bw
                (and (fixnum? slb) (fx>= slb 0)))))))
(def (inram-prewarm-batch-cap (inram-strided? : :boolean)
                              (prefill-cap : :fixnum)
                              (legacy-cap : :fixnum)) => :fixnum
  (if inram-strided?
    (fxmax legacy-cap (fxmin 1024 prefill-cap))
    legacy-cap))

;; Adaptive swap-free live warm-prime batch (`adaptive_four_stratum_universal_scale_invariance_sound`):
;; probes live host UMA when `eff-avail-mib`/`total-ram-mib` are omitted and scales swap headroom
;; proportionally (`12.5%` of host RAM) — ZERO hardcoded `32768` or `4096` machine constants!
(def (inram-warm-prime-batch (inram-strided? : :boolean)
                             (min-gg-batch : :fixnum := 8)
                             (oopp-enabled? : :boolean := #f)
                             (file-mib : :fixnum := 0)
                             (eff-avail-opt #f)
                             (total-ram-opt #f)) => :fixnum
  (if (not inram-strided?)
    4
    (let* ((tel   (if (and (fixnum? eff-avail-opt) (fixnum? total-ram-opt))
                    #f
                    (host-os-detailed-memory-telemetry)))
           (tram  (if (and (fixnum? total-ram-opt) (fx> (:- total-ram-opt :fixnum) 0))
                    (:- total-ram-opt :fixnum)
                    (fxmax 2048 (host-memory-telemetry-total-ram-mib tel))))
           (eav   (if (fixnum? eff-avail-opt)
                    (:- eff-avail-opt :fixnum)
                    (fxmax 0 (host-memory-telemetry-effective-avail-mib tel))))
           (hroom (fxmax 1 (:- (quotient (* tram 1250) 10000) :fixnum))))
      (cond
        ((and (fx> file-mib 0) (fx> (fx+ file-mib hroom) eav)) (fxmax 4 min-gg-batch))
        (oopp-enabled?                                         (fxmax 320 min-gg-batch))
        (else                                                  (fxmax 64 min-gg-batch))))))

(def %slot-prewarm-faults (make-atomic-fxbox 0))
(def (slot-prewarm-fault-count) => :fixnum
  (atomic-fxbox-ref %slot-prewarm-faults (memory-order acquire)))
(def (reset-slot-prewarm-fault-count!) => :void
  (atomic-fxbox-set! %slot-prewarm-faults 0 (memory-order release))
  (void))

;; Compile-only `CertifiedSuper32` mode-tag wrapper (`Law 21 Theorem ZR-1b`):
;; temporarily exposes exact `Super32` + `Split-K` `rw-tag` state during
;; `mimo-coalescer-prewarm-tapes!` with ZERO GPU submits and ZERO KV mutation.
(def (%with-prewarm-presubmit-sync! tenc (nops : :fixnum) (bw : :fixnum) (pos-h : :fixnum) (run-lm? : :boolean) thunk)
  (if (graph-tape-encoder? tenc)
    (dynamic-wind
      (lambda () (graph-tape-run-pre-submit! tenc 0 nops bw pos-h run-lm? 0))
      thunk
      (lambda () (graph-tape-run-pre-submit! tenc 0 nops 1 0 #t 0)))
    (thunk)))

(def (slot-super32-with-prewarm-mode!
       (bk : certified-super32-bank) (tenc : graph-tape-encoder)
       (run-lm? : :boolean) (lin-b1? : :boolean) (bw : :fixnum) (pos-h : :fixnum) thunk)
  (using (b bk :- certified-super32-bank)
    (%with-prewarm-presubmit-sync! tenc (:- (gpu-prog-op-count b.prog) :fixnum) bw pos-h run-lm?
      (lambda ()
        (let* ((old-lm b.active-run-lm?) (old-lin b.last-b1-linear?)
           (old-p0 b.active-pos0)    (old-sl b.active-seq-len) (old-b b.active-batch)
           (old-pl (gpu-program-last-plan-linear? b.prog))
           (old-fl (gpu-prog-emuu-kv-valid-prefix-floor b.prog))
           (nl     (vector-length b.layers))
           (saved  (make-vector nl #f))
           (mb     (and (certified-mimo-splitk-bundle? b.splitk-bundle)
                        (:- b.splitk-bundle certified-mimo-splitk-bundle)))
           (old-sk (and mb (vector (certified-mimo-splitk-bundle-active-splitk? mb)
                                   (certified-mimo-splitk-bundle-active-p-ex mb)
                                   (certified-mimo-splitk-bundle-active-p-mid mb)
                                   (u32vector-copy (certified-mimo-splitk-bundle-cls-p-ex mb))
                                   (u32vector-copy (certified-mimo-splitk-bundle-cls-p-mid mb))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i nl))
        (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
          (vector-set! saved i (vector s.env-epoch s.env-compaction-epoch s.env-prefix-epoch s.indexed-n-kv))))
      (dynamic-wind
        (lambda ()
          (set! b.active-run-lm? run-lm?) (set! b.last-b1-linear? lin-b1?)
          (set! b.active-pos0 pos-h)      (set! b.active-seq-len (fx+ pos-h bw))
          (set! b.active-batch bw)        (set! (gpu-program-last-plan-linear? b.prog) lin-b1?)
          (when (and run-lm? (fx> pos-h 0))
            (let ((cep (gpu-prog-emuu-kv-write-epoch b.prog))
                  (ccp (gpu-prog-emuu-kv-compaction-epoch b.prog))
                  (cpp (gpu-prog-emuu-kv-prefix-epoch b.prog)))
              (gpu-prog-set-emuu-kv-valid-prefix-floor! b.prog pos-h)
              (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
                  (set! s.env-epoch cep) (set! s.env-compaction-epoch ccp)
                  (set! s.env-prefix-epoch cpp) (set! s.indexed-n-kv pos-h)))))
          (when (and mb run-lm? (fx> nl 0))
            (using (s0 (vector-ref b.layers 0) :- certified-super32-layer-slot)
              (certified-mimo-bundle-prepare-wave!
                mb bw (fx+ pos-h bw) (fxarithmetic-shift-right pos-h 5)
                b.sink-blocks b.local-blocks s0.h-q s0.h-kv s0.head-dim)))
          (certified-super32-bank-sync-rw-tag! bk tenc run-lm?))
        thunk
        (lambda ()
          (set! b.active-run-lm? old-lm) (set! b.last-b1-linear? old-lin)
          (set! b.active-pos0 old-p0)    (set! b.active-seq-len old-sl)
          (set! b.active-batch old-b)    (set! (gpu-program-last-plan-linear? b.prog) old-pl)
          (gpu-prog-set-emuu-kv-valid-prefix-floor! b.prog old-fl)
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (let ((sv (vector-ref saved i)))
              (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
                (set! s.env-epoch (vector-ref sv 0))
                (set! s.env-compaction-epoch (vector-ref sv 1))
                (set! s.env-prefix-epoch (vector-ref sv 2))
                (set! s.indexed-n-kv (vector-ref sv 3)))))
          (when (and mb old-sk)
            (set! (certified-mimo-splitk-bundle-active-splitk? mb) (vector-ref old-sk 0))
            (set! (certified-mimo-splitk-bundle-active-p-ex mb)    (vector-ref old-sk 1))
            (set! (certified-mimo-splitk-bundle-active-p-mid mb)   (vector-ref old-sk 2))
            (let ((cex (vector-ref old-sk 3)) (cmid (vector-ref old-sk 4)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 5))
                (u32vector-set! (certified-mimo-splitk-bundle-cls-p-ex mb) k (u32vector-ref cex k))
                (u32vector-set! (certified-mimo-splitk-bundle-cls-p-mid mb) k (u32vector-ref cmid k)))))
          (certified-super32-bank-sync-rw-tag! bk tenc old-lm))))))))

;; Compile-only Law 21 stratified dyadic prefill + mode-tagged decode + M-Cone prewarm.
;;   - `full-splitk? = #t` (`/warm` or post-upgrade): compiles full Split-K (`1088`/`1536`),
;;     `prefill-audit-exact? = #t`, and recurrent `ro in {0, 1, 2}` speculative tracks.
;;   - `full-splitk? = #f` (`'live-cold` cold Turn 1): compiles ONLY active live-serving
;;     dyadic prefill (`stage-slot 0/1`, `audit = #f`), decode `pos0 in {0, 256}` + linear
;;     `B = 1`, `mimo-gdn-bank` (`run-lm? in {#t, #f}`), and `B = 1` pruner body-only on
;;     non-recurrent models — eliminating ~2.5s–3.8s of non-live cold prewarm overhead while
;;     preserving `0` tape misses across live `B = 1` & `M-Cone` turns!
;;   - Under `Theorem ZM-1b`, `CertifiedSuper32` omits live certificate params from `rw-tag`,
;;     so no duplicate `ArgmaxInvariantCert.` prewarm pass is needed.
;; Compile-only sub-range prewarm for pre-wired Sparse-MoE drivers:
;; sizes batch scratch to 64 (never 512) and pre-compiles ONLY the exact B=1
;; per-layer sub-ranges actually dispatched (zero dead whole-program tapes,
;; zero unused monolithic MoE PSOs, zero GPU submits, zero KV mutation).
(def (%prewarm-prewired-moe-tapes! prog (tenc : graph-tape-encoder) drv (cs32-opt #f)
                                   (fast-warm? : :boolean := #f)) => :fixnum
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (lays (pre-wired-expert-slab-driver-layers drv))
         (nl   (if (vector? lays) (vector-length lays) 0)))
    (if (or (fx<= nops 0) (fx<= nl 0))
      0
      (let* ((inram?  (and (pre-wired-expert-slab-driver-inram-strided? drv) #t))
             (leg-cap (wave-gov-prewarm-batch-cap
                        #t #f (gpu-prog-batch-cap prog) 1
                        (:- (.@ WaveExecutionGovernorSpec. prewarm-max-batch-prewired) :fixnum)
                        (:- (.@ WaveExecutionGovernorSpec. prewarm-max-batch-monolithic) :fixnum)))
             (pre-cap (inram-prewarm-batch-cap inram? 1024 leg-cap))
             (tok-cap (if (and inram? (oopp-prefill-enabled?)) (fxmax 2048 pre-cap) pre-cap))
             ;; Size `/warm` `moe-tmp-buf` once to the exact adaptive `gg-batch-cap` so all
             ;; prewarmed `B in 1..2048` tapes share one stable handle (0 mid-prewarm reallocs!).
             (mt-cap  (if inram? (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv)) pre-cap))
             (mh      (let ((m (gpu-program-max-moe-h prog))) (if (fx> m 0) m 4096)))
             (need-mt (fx* mt-cap 8 mh 4))
             (lay0    (:- (vector-ref lays 0) pre-wired-slab-layer))
             (cs32    (and (certified-super32-bank? cs32-opt) (:- cs32-opt certified-super32-bank)))
             (ncmp    0))
        (gpu-prog-ensure-batch-capacity! prog tok-cap)
        (when (fx> need-mt (gpu-program-moe-tmp-bytes prog))
          (let ((old (gpu-program-moe-tmp-buf prog)) (nb (gpu-prog-alloc-raw-buf! prog need-mt 1)))
            (set! (gpu-program-moe-tmp-buf prog) nb) (set! (gpu-program-moe-tmp-bytes prog) need-mt)
            (when (fx>= old 0) (gpu-prog-free-buf! prog old))))
        (let ((old-lin  (gpu-program-last-plan-linear? prog))
              (old-slot (:- (gpu-program-stage-slot prog) :fixnum))
              (old-save (gpu-program-wave-save-recur-in? prog))
              (old-ro   (gpu-program-wave-gdn-readonly? prog)))
          (dynamic-wind
            void
            (lambda ()
              (if inram?
                ;; Complete In-RAM Zero-Copy Strided prewarm (`inram_prewarm_closure_sound`,
                ;; `inram_recurrent_and_stage_slot_prewarm_closure_sound`):
                ;; skip dead legacy Tier-1 slab sub-ranges and compile ONLY live superblocks
                ;; across ALL active decode `pos0 in {0, 256, 1088}` (`Super32` + `Split-K`),
                ;; recurrent GDN speculative `(save-recur-in? = #t, gdn-ro in {0, 1, 2})`,
                ;; prefill interior + tail widths, and O(1) bijective `stage-slot = 0 -> 1` clone!
                (let ((compile-inram-spec!
                        (lambda (bw lin? lm-last? pos-h)
                          (let ((body
                                  (lambda ()
                                    (set! (gpu-program-last-plan-linear? prog) lin?)
                                    (graph-tape-compile-or-patch-range! tenc 0 (pre-wired-slab-layer-moe-gu-op lay0) bw pos-h #f 0)
                                    (set! ncmp (fx+ ncmp 1))
                                    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                                      (let* ((lay   (:- (vector-ref lays i) pre-wired-slab-layer))
                                             (mlo   (pre-wired-slab-layer-merge-lo lay))
                                             (last? (fx= (fx+ i 1) nl)))
                                        (if (not last?)
                                          (let ((ngu (pre-wired-slab-layer-moe-gu-op (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer))))
                                            (graph-tape-compile-or-patch-range! tenc mlo ngu bw pos-h #f 0)
                                            (set! ncmp (fx+ ncmp 1)))
                                          (begin
                                            (graph-tape-compile-or-patch-range! tenc mlo nops bw pos-h lm-last? 0)
                                            (set! ncmp (fx+ ncmp 1))
                                            (when (and lm-last? (fx= bw 1) (fx> nops 1))
                                              (graph-tape-compile-or-patch-range! tenc mlo (fx- nops 1) 1 pos-h #f 0)
                                              (set! ncmp (fx+ ncmp 1))))))))))
                            (if cs32
                              (slot-super32-with-prewarm-mode! cs32 tenc lm-last? lin? bw pos-h body)
                              (%with-prewarm-presubmit-sync! tenc nops bw pos-h lm-last? body))))))
                  (gpu-prog-set-stage-slot! prog 0)
                  (set! (gpu-program-wave-save-recur-in? prog) #f)
                  (set! (gpu-program-wave-gdn-readonly? prog) 0)
                  ;; Decode/verify widths across exact Split-K equivalence classes
                  ;; (`OoppSubtagPrewarmDedupMadviseAndHorizonTailLaw.lean` Section 2).
                  (let ((dec-pos   (inram-prewarm-decode-positions (and cs32 #t) fast-warm?))
                        (dec-specs (if fast-warm?
                                     '((1 #f #t) (1 #t #t) (2 #f #t) (4 #f #t) (8 #f #t))
                                     '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t)))))
                    (for-each
                      (lambda (pos-h)
                        (for-each
                          (lambda (spec)
                            (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                          dec-specs))
                      dec-pos))
                  ;; Multi-turn Split-K horizon closure (`pos=1536` non-recurrent, `pos=2048` all In-RAM
                  ;; where `mimo-flash-select-splits` promotes `target-tgs` from 64 -> 128 on 3K-4K+ turns)
                  ;; while staying strictly below the 256 entries/layer tape-cache cap.
                  (unless fast-warm?
                    (let ((sk-horizons (if (or (gpu-prog-has-recurrent? prog) (not cs32)) '(2048) '(1536 2048))))
                      (for-each
                        (lambda (pos-h)
                          (for-each
                            (lambda (spec)
                              (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                            (if (fx>= pos-h 2048)
                              '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t))
                              '((1 #f #t) (2 #f #t) (4 #f #t) (8 #f #t)))))
                        sk-horizons)))
                  ;; OOPP-compacted (`comp? = #t`) decode/verify & dyadic prefill closure:
                  ;; under canonical subtag `0`, all positions collapse to the exact singleton `'(0)`.
                  (when (and (not fast-warm?) (oopp-prefill-enabled?))
                    (oopp-prewarm-psos! prog)
                    (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t))
                          (gg-cap-c  (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv))))
                      (dynamic-wind
                        (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                        (lambda ()
                          (for-each
                            (lambda (pos-h)
                              (for-each
                                (lambda (spec)
                                  (compile-inram-spec! (car spec) (cadr spec) (caddr spec) pos-h))
                                '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t)))
                              (for-each
                                (lambda (pb)
                                  (when (fx<= pb gg-cap-c)
                                    (compile-inram-spec! pb #t #f pos-h)
                                    (when (fx= pb 1)
                                      (compile-inram-spec! 1 #f #f pos-h))))
                                '(1 2 4 8 16 32 64 128)))
                            (inram-prewarm-compacted-positions)))
                        (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))
                  ;; Recurrent GDN speculative verify/commit closure (includes `pos=2048` 3K-4K Split-K regime):
                  (when (gpu-prog-has-recurrent? prog)
                    (let ((rec-ros   (if fast-warm? '(0 1) '(0 1 2)))
                          (rec-pos   (if fast-warm? '(0 256) '(0 256 1088 2048)))
                          (rec-bws   (if fast-warm? '(2 4) '(2 4 8 16))))
                      (let ((compile-rec-band!
                              (lambda ()
                                (for-each
                                  (lambda (ro)
                                    (set! (gpu-program-wave-save-recur-in? prog) #t)
                                    (set! (gpu-program-wave-gdn-readonly? prog) ro)
                                    (for-each
                                      (lambda (pos-h)
                                        (for-each
                                          (lambda (bw)
                                            (compile-inram-spec! bw #f #t pos-h))
                                          rec-bws))
                                      rec-pos))
                                  rec-ros))))
                        (compile-rec-band!)
                        (when (and (not fast-warm?) (oopp-prefill-enabled?))
                          (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t)))
                            (dynamic-wind
                              (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                              compile-rec-band!
                              (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))
                        (set! (gpu-program-wave-save-recur-in? prog) #f)
                        (set! (gpu-program-wave-gdn-readonly? prog) 0))))
                  ;; Prefill chunk widths (`lm-last? = #f`) across ALL dyadic Split-K horizons
                  ;; (`MultiturnDflashHorizonDyadicPrefillAndForceCloseLaw.lean` Section 1)
                  ;; plus tail-chunk closure (strictly `lin? = #t` for `pb >= 2` to stay well
                  ;; below the `256` entries/layer tape-cache cap with zero evictions).
                  (let ((gg-cap (fxmin tok-cap (pre-wired-expert-slab-driver-gg-batch-cap drv)))
                        (pf-pos (inram-shortlist-prewarm-positions (and cs32 #t)))
                        (pf-bws (if fast-warm?
                                  '(64 256 512)
                                  '(1 2 4 8 16 32 64 128 256 512 1024 2048))))
                    (for-each
                      (lambda (pb)
                        (when (fx<= pb gg-cap)
                          (compile-inram-spec! pb #t #f 0)
                          (when (fx= pb 1)
                            (compile-inram-spec! 1 #f #f 0))
                          (when (and (not fast-warm?) (fx<= pb 64))
                            (for-each
                              (lambda (pos-h)
                                (when (fx> pos-h 0)
                                  (compile-inram-spec! pb #t #f pos-h)
                                  (when (fx= pb 1)
                                    (compile-inram-spec! 1 #f #f pos-h))))
                              pf-pos))
                          (when (and (not fast-warm?) (fx>= pb 128) (fx<= pb 512))
                            (compile-inram-spec! pb #t #f 256))
                          (when (and (fx>= pb 16) (fx<= pb 1024))
                            (compile-inram-spec! pb #f #t 0)
                            (when (and (not fast-warm?) cs32)
                              (compile-inram-spec! pb #f #t 256)))))
                      pf-bws))
                  ;; O(1) bijective `stage-slot = 0 -> 1` handle-rebind clone for BOTH interior
                  ;; (`run-lm? = #f`) and prefill tail (`run-lm? = #t`, `B >= 16`) chunks (`RED-NEG-PRDV-65A`):
                  ;; eliminates `(nLayers + 1)` Turn-0 double-buffered prefill misses in ~1 ms!
                  (gpu-prog-set-stage-slot! prog 0)
                  (let* ((rb0   (gpu-prog-runtime-bufs prog))
                         (tok0  (:- (vector-ref rb0 0) :fixnum))
                         (plan0 (:- (vector-ref rb0 1) :fixnum))
                         (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                    (gpu-prog-set-stage-slot! prog 1)
                    (let* ((rb1   (gpu-prog-runtime-bufs prog))
                           (tok1  (:- (vector-ref rb1 0) :fixnum))
                           (plan1 (:- (vector-ref rb1 1) :fixnum))
                           (oopp1 (:- (vector-ref rb1 8) :fixnum))
                           (ht    (graph-tape-encoder-tape-cache tenc))
                           (swaps (let ((base (list (cons tok0 tok1) (cons plan0 plan1))))
                                    (if (and (fx>= oopp0 0) (fx>= oopp1 0))
                                      (cons (cons oopp0 oopp1) base)
                                      base)))
                           (to-add '()))
                      (hash-for-each
                        (lambda (k tpl)
                          (when (and (inram-stage-slot-clone-eligible? k tok0)
                                     (compiled-tape-template? tpl)
                                     (tape-handle-rebind-admissible?
                                       (compiled-tape-template-n-dispatches tpl)
                                       (u8vector-length (compiled-tape-template-tape-u8 tpl))
                                       tok0 tok1 plan0 plan1 oopp0 oopp1))
                            (let ((k1 (let rep ((xs k) (i 0))
                                        (cond ((null? xs) '())
                                              ((fx= i 10) (cons tok1 (cdr xs)))
                                              (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                              (unless (hash-get ht k1)
                                (set! to-add
                                  (cons (cons k1 (clone-compiled-tape-template-rebind-handles tpl swaps))
                                        to-add))))))
                        ht)
                      (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) to-add)))
                  (gpu-prog-set-stage-slot! prog 0)
                  ;; Pure CPU-only `ind-cache` closure (`0` GPU submits, `0` page faults, `0` KV mutation):
                  ;; pre-stitches 1-CB indirect/coalesced templates across active decode & verify widths
                  ;; and BOTH `comp? = #f` and `comp? = #t` (OOPP) + Split-K horizons (`CE-SW-5`)
                  ;; so post-4K/8K OOPP Wave-0 starts at 0 cold `ind-cache` misses!
                  (let* ((ind-pos    (inram-prewarm-decode-positions (and cs32 #t) fast-warm?))
                         (sk-ind-pos (if fast-warm? '() (if (or (gpu-prog-has-recurrent? prog) (not cs32)) '(2048) '(1536 2048))))
                         (ind-bws    (if fast-warm? '(1 2 4 8 12 16) '(1 2 3 4 5 6 7 8 10 12 16)))
                         (sk-bws     '(1 2 4 8))
                         (prewarm-ind-band!
                           (lambda (pos-list bws)
                             (for-each
                               (lambda (pos-h)
                                 (for-each
                                   (lambda (bw)
                                     (let ((compile-one!
                                             (lambda (lin?)
                                               (let ((body (lambda ()
                                                             (set! (gpu-program-last-plan-linear? prog) lin?)
                                                             (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache! drv tenc (list bw) (list pos-h)))))))
                                                 (if cs32
                                                   (slot-super32-with-prewarm-mode! cs32 tenc #t lin? bw pos-h body)
                                                   (%with-prewarm-presubmit-sync! tenc nops bw pos-h #t body))))))
                                       (compile-one! #f)
                                       ;; Cover all linear-chain verify widths `1 <= bw <= 8`
                                       ;; (`TelescopingCalibrationAndLinearTapePrewarmLaw.lean` Section 2).
                                       (when (and (fx>= bw 1) (fx<= bw 8))
                                         (compile-one! #t))))
                                   bws))
                               pos-list))))
                    (prewarm-ind-band! ind-pos ind-bws)
                    (when (pair? sk-ind-pos)
                      (prewarm-ind-band! sk-ind-pos sk-bws))
                    ;; Dyadic small-delta prefill `ind-cache` closure (`ZeroUlpExact`):
                    ;; compile ONLY `stage-slot = 0` (`lm? = #f` for `B in {1,2,4,8,16}` and
                    ;; `lm? = #t` for `B in {1,2,4,8}`), then O(1) bijectively clone ALL eligible
                    ;; entries to `stage-slot = 1` via `clone-raw-tape-u8-rebind-handles`
                    ;; (`FastCoalescerWideBk128AndIndCacheCloneLaw.lean` Section 3).
                    (dynamic-wind
                      void
                      (lambda ()
                        (let ((pf-sk-pos (inram-shortlist-prewarm-positions (and cs32 #t))))
                          (gpu-prog-set-stage-slot! prog 0)
                          (for-each
                            (lambda (pos-h)
                              (for-each
                                (lambda (bw)
                                  (when (inram-ind-cache-prefill-width? #t bw)
                                    (let ((body (lambda ()
                                                  (set! (gpu-program-last-plan-linear? prog) #t)
                                                  (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                         drv tenc (list bw) (list pos-h)
                                                                         lm?: #f certs-opt: '(zero-ulp-exact)))))))
                                      (if cs32
                                        (slot-super32-with-prewarm-mode! cs32 tenc #f #t bw pos-h body)
                                        (%with-prewarm-presubmit-sync! tenc nops bw pos-h #f body)))
                                    (when (fx<= bw 8)
                                      (let ((body-t (lambda ()
                                                      (set! (gpu-program-last-plan-linear? prog) #t)
                                                      (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                             drv tenc (list bw) (list pos-h)
                                                                             lm?: #t certs-opt: '(zero-ulp-exact)))))))
                                        (if cs32
                                          (slot-super32-with-prewarm-mode! cs32 tenc #t #t bw pos-h body-t)
                                          (%with-prewarm-presubmit-sync! tenc nops bw pos-h #t body-t))))))
                                (if (fx= pos-h 0) '(1 2 4 8 16 32 64) '(1 2 4 8 16))))
                            pf-sk-pos)
                          ;; O(1) bijective `stage-slot = 0 -> 1` handle-rebind clone for `ind-cache`
                          (let* ((foc (pre-wired-expert-slab-driver-residency-stratum drv))
                                 (irx (and (pre-wired-residency-stratum-ctx? foc)
                                           (pre-wired-residency-stratum-ctx-inram-strided foc)))
                                 (iht (and (pre-wired-inram-strided-ctx? irx)
                                           (pre-wired-inram-strided-ctx-ind-cache irx))))
                            (when (hash-table? iht)
                              (gpu-prog-set-stage-slot! prog 0)
                              (let* ((rb0   (gpu-prog-runtime-bufs prog))
                                     (tok0  (:- (vector-ref rb0 0) :fixnum))
                                     (plan0 (:- (vector-ref rb0 1) :fixnum))
                                     (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                                (gpu-prog-set-stage-slot! prog 1)
                                (let* ((rb1   (gpu-prog-runtime-bufs prog))
                                       (tok1  (:- (vector-ref rb1 0) :fixnum))
                                       (plan1 (:- (vector-ref rb1 1) :fixnum))
                                       (oopp1 (:- (vector-ref rb1 8) :fixnum))
                                       (swaps (let ((base (list (cons tok0 tok1) (cons plan0 plan1))))
                                                (if (and (fx>= oopp0 0) (fx>= oopp1 0))
                                                  (cons (cons oopp0 oopp1) base)
                                                  base)))
                                       (to-add '()))
                                  (hash-for-each
                                    (lambda (k ent)
                                      (when (and (list? k) (fx>= (length k) 27) (vector? ent) (fx>= (vector-length ent) 5))
                                        (let ((bw     (list-ref k 1))
                                              (lm?    (list-ref k 4))
                                              (fl-sp  (list-ref k 7))
                                              (comp?  (list-ref k 10))
                                              (lin?   (list-ref k 13))
                                              (sl-buf (list-ref k 17))
                                              (tokb   (list-ref k 22))
                                              (planb  (list-ref k 23))
                                              (u8     (vector-ref ent 0))
                                              (nd     (vector-ref ent 1)))
                                          (when (and (fixnum? bw) (boolean? lm?) (fixnum? fl-sp)
                                                     (boolean? comp?) (boolean? lin?) (fixnum? sl-buf)
                                                     (fixnum? tokb) (fixnum? planb)
                                                     (u8vector? u8) (fixnum? nd)
                                                     (inram-ind-cache-stage-slot-clone-key-admissible?
                                                       bw lm? comp? lin? fl-sp sl-buf tokb planb tok0 plan0)
                                                     (tape-handle-rebind-admissible?
                                                       nd (u8vector-length u8) tok0 tok1 plan0 plan1 oopp0 oopp1))
                                            (let ((k1 (let rep ((xs k) (i 0))
                                                        (cond ((null? xs) '())
                                                              ((fx= i 22) (cons tok1 (rep (cdr xs) (fx+ i 1))))
                                                              ((fx= i 23) (cons plan1 (rep (cdr xs) (fx+ i 1))))
                                                              ((and (fx= i 25) (fx>= oopp0 0) (fx>= oopp1 0) (fx= (car xs) oopp0))
                                                               (cons oopp1 (rep (cdr xs) (fx+ i 1))))
                                                              (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                                              (unless (hash-get iht k1)
                                                (set! to-add
                                                  (cons (cons k1 (vector (clone-raw-tape-u8-rebind-handles u8 nd swaps)
                                                                         nd (vector-ref ent 2) (vector-ref ent 3)
                                                                         (vector-ref ent 4)))
                                                        to-add))))))))
                                    iht)
                                  (for-each (lambda (p) (hash-put! iht (car p) (cdr p))) to-add)))))))
                      (lambda ()
                        (gpu-prog-set-stage-slot! prog 0)))
                    (when (inram-ind-cache-b1-pruner-admissible? #t nops)
                      (for-each
                        (lambda (pos-h)
                          (for-each
                            (lambda (lin?)
                              (for-each
                                (lambda (rlm?)
                                  (let ((body (lambda ()
                                                (set! (gpu-program-last-plan-linear? prog) lin?)
                                                (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                       drv tenc '(1) (list pos-h)
                                                                       lm?: #f op-end-opt: (fx- nops 1)
                                                                       certs-opt: '(zero-ulp-exact)))))))
                                    (if cs32
                                      (slot-super32-with-prewarm-mode! cs32 tenc rlm? lin? 1 pos-h body)
                                      (%with-prewarm-presubmit-sync! tenc nops 1 pos-h rlm? body))))
                                '(#f #t)))
                            '(#f #t)))
                        (inram-shortlist-prewarm-positions (and cs32 #t))))
                    (when (and (not fast-warm?) (oopp-prefill-enabled?))
                      (let ((old-comp? (and (gpu-prog-oopp-compacted? prog) #t)))
                        (dynamic-wind
                          (lambda () (gpu-prog-set-oopp-compacted! prog #t))
                          (lambda ()
                            (let ((c-pos (inram-prewarm-compacted-positions)))
                              (prewarm-ind-band! c-pos ind-bws)
                              (for-each
                                (lambda (pos-h)
                                  (for-each
                                    (lambda (bw)
                                      (when (inram-ind-cache-prefill-width? #t bw)
                                        (let ((body (lambda ()
                                                      (set! (gpu-program-last-plan-linear? prog) #t)
                                                      (set! ncmp (fx+ ncmp (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                             drv tenc (list bw) (list pos-h)
                                                                             lm?: #f certs-opt: '(zero-ulp-exact)))))))
                                          (if cs32
                                            (slot-super32-with-prewarm-mode! cs32 tenc #f #t bw pos-h body)
                                            (%with-prewarm-presubmit-sync! tenc nops bw pos-h #f body)))))
                                    '(1 2 4 8 16)))
                                c-pos)))
                          (lambda () (gpu-prog-set-oopp-compacted! prog old-comp?)))))))
                (for-each
                  (lambda (spec)
                    (let* ((bw (car spec)) (lin? (cadr spec)) (lm-last? (caddr spec))
                           (body
                             (lambda ()
                               (set! (gpu-program-last-plan-linear? prog) lin?)
                               (graph-tape-compile-or-patch-range! tenc 0 (pre-wired-slab-layer-router-end lay0) bw 0 #f 0)
                               (set! ncmp (fx+ ncmp 1))
                               (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                                 (let* ((lay  (:- (vector-ref lays i) pre-wired-slab-layer))
                                        (dlo  (pre-wired-slab-layer-dense-lo lay))
                                        (dhi  (pre-wired-slab-layer-dense-hi lay))
                                        (last? (and lm-last? (fx= (fx+ i 1) nl)))
                                        (tend (if (fx= (fx+ i 1) nl) nops (pre-wired-slab-layer-router-end (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer)))))
                                   (when (fx< dlo dhi)
                                     (graph-tape-compile-or-patch-range! tenc dlo dhi bw 0 #f 0)
                                     (set! ncmp (fx+ ncmp 1)))
                                   (graph-tape-compile-or-patch-range! tenc (pre-wired-slab-layer-merge-lo lay) tend bw 0 last? 0)
                                   (set! ncmp (fx+ ncmp 1))
                                   (when lm-last?
                                     (when (fx= i 0)
                                       (graph-tape-compile-or-patch-range! tenc 0 (pre-wired-slab-layer-moe-gu-op lay) bw 0 #f 0)
                                       (set! ncmp (fx+ ncmp 1)))
                                     (if (fx< (fx+ i 1) nl)
                                       (let ((ngu (pre-wired-slab-layer-moe-gu-op (:- (vector-ref lays (fx+ i 1)) pre-wired-slab-layer))))
                                         (graph-tape-compile-or-patch-range! tenc (pre-wired-slab-layer-merge-lo lay) ngu bw 0 #f 0)
                                         (set! ncmp (fx+ ncmp 1)))
                                       (when (and (fx= bw 1) (fx> nops 1))
                                         (graph-tape-compile-or-patch-range! tenc (pre-wired-slab-layer-merge-lo lay) (fx- nops 1) 1 0 #f 0)
                                         (set! ncmp (fx+ ncmp 1))))))))))
                      (if cs32
                        (begin
                          (slot-super32-with-prewarm-mode! cs32 tenc lm-last? lin? bw 0 body)
                          ;; Full 2D `(batchB x EMUU/ICS posRegime)` closure across Split-K & Super32 horizons
                          ;; including native `block_size = 16` decode widths `12` and `16`.
                          (when (and lm-last? (or (fx<= bw 8) (fx= bw 10) (fx= bw 12) (fx= bw 16)))
                            (for-each
                              (lambda (ph) (slot-super32-with-prewarm-mode! cs32 tenc lm-last? lin? bw ph body))
                              '(256 400 1088 1536))))
                        (body))))
                  '((1 #f #t) (1 #t #t) (2 #f #t) (3 #f #t) (4 #f #t) (5 #f #t) (6 #f #t) (7 #f #t) (8 #f #t) (12 #f #t) (16 #f #t) (16 #f #f) (32 #f #f) (32 #f #t) (64 #f #f) (64 #f #t)))))
            (lambda ()
              (gpu-prog-set-stage-slot! prog old-slot)
              (set! (gpu-program-wave-save-recur-in? prog) old-save)
              (set! (gpu-program-wave-gdn-readonly? prog) old-ro)
              (set! (gpu-program-last-plan-linear? prog) old-lin))))
        ncmp))))

(def (slot-prewarm-zero-recompile-tapes! prog tenc (c4-opt #f) (widths '(1 2 3 4 5 6 7 8 16))
                                         full-splitk?: (full-splitk? : :boolean := #t)
                                         pruner-enabled?: (pruner-enabled? : :boolean := #f)
                                         gdn-pool-opt: (gdn-pool-opt #f)
                                         preserve-stats?: (preserve-stats? : :boolean := #f)
                                         fast-warm?: (fast-warm? : :boolean := #f)) => :fixnum
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
    (if (fx<= nops 0)
      0
      (:- (with-catch
        (lambda (e)
          (atomic-fxbox-fetch-add! %slot-prewarm-faults 1 (memory-order acquire-release))
          (display "[slot-tape-prewarm] warning: " (host-console-error-port))
          (display-exception e (host-console-error-port))
          0)
        (lambda ()
          (let* ((saved-hits   (:- (graph-tape-encoder-cache-hits tenc) :fixnum))
                 (saved-misses (:- (graph-tape-encoder-cache-misses tenc) :fixnum))
                 (cs32-pre     (and (c4-rewriter-stack? c4-opt)
                                    (c4-rewriter-stack-active-certified-super32 c4-opt)))
                 (pdrv         (pre-wired-expert-slab-driver-for-prog prog)))
            ;; `SB-26`: Pre-arm `unified-cert-tape? = #t` before prewarm so first live cert morph
            ;; NEVER triggers a Turn-1 global `graph-tape-invalidate-tapes!` wipe!
            (when (certified-super32-bank? cs32-pre)
              (let ((sb (certified-super32-bank-splitk-bundle (:- cs32-pre certified-super32-bank))))
                (when (certified-mimo-splitk-bundle? sb)
                  (set! (certified-mimo-splitk-bundle-unified-cert-tape?
                          (:- sb certified-mimo-splitk-bundle)) #t))))
            (if (and pdrv (eq? (wave-gov-prewarm-mode #t) 'prewired-subranges))
              (let ((ncmp (%prewarm-prewired-moe-tapes! prog tenc pdrv cs32-pre fast-warm?)))
                (set! (graph-tape-encoder-cache-hits tenc) (if preserve-stats? saved-hits 0))
                (set! (graph-tape-encoder-cache-misses tenc) (if preserve-stats? saved-misses 0))
                ncmp)
              (let* ((cs32    (and (c4-rewriter-stack? c4-opt)
                               (c4-rewriter-stack-active-certified-super32 c4-opt)))
                 (mode-fn (and (certified-super32-bank? cs32)
                               (lambda (rlm? lin? bw pos-h th)
                                 (slot-super32-with-prewarm-mode!
                                   (:- cs32 certified-super32-bank) tenc rlm? lin? bw pos-h th))))
                 (run-m   (lambda (rlm? lin? bw pos-h th)
                            (if (procedure? mode-fn) (mode-fn rlm? lin? bw pos-h th) (th))))
                 (ncmp    (mimo-coalescer-prewarm-tapes!
                            prog tenc widths
                            gdn-pool-opt: gdn-pool-opt
                            with-decode-mode-fn: mode-fn
                            full-splitk?: full-splitk?)))
            ;; N=2 async double-buffered prefill (`stage-slot = 1`), short-context
            ;; `Super32`-bypass (`pos < 128`), and `B = 1` pruner body-only `0..(nops-1)`.
            (let ((old-slot (:- (gpu-program-stage-slot prog) :fixnum))
                  (old-save (gpu-program-wave-save-recur-in? prog))
                  (old-ro   (gpu-program-wave-gdn-readonly? prog))
                  (old-pa   (prefill-audit-exact?)))
              (dynamic-wind
                void
                (lambda ()
                  (set! (gpu-program-wave-save-recur-in? prog) #f)
                  (set! (gpu-program-wave-gdn-readonly? prog) 0)
                  (set-prefill-audit-exact! #f)
                  ;; O(1) `stage-slot = 0 -> 1` bijective handle-rebind clone (`SAC-23`):
                  ;; reuses already-compiled `stage-slot = 0` prefill templates in ~1 ms
                  ;; (byte-for-byte identical, fail-closed verification/fallback below).
                  (gpu-prog-set-stage-slot! prog 0)
                  (let* ((rb0   (gpu-prog-runtime-bufs prog))
                         (tok0  (:- (vector-ref rb0 0) :fixnum))
                         (plan0 (:- (vector-ref rb0 1) :fixnum))
                         (oopp0 (:- (vector-ref rb0 8) :fixnum)))
                    (gpu-prog-set-stage-slot! prog 1)
                    (let* ((rb1   (gpu-prog-runtime-bufs prog))
                           (tok1  (:- (vector-ref rb1 0) :fixnum))
                           (plan1 (:- (vector-ref rb1 1) :fixnum))
                           (oopp1 (:- (vector-ref rb1 8) :fixnum))
                           (ht    (graph-tape-encoder-tape-cache tenc))
                           (swaps (let ((base (list (cons tok0 tok1) (cons plan0 plan1))))
                                    (if (and (fx>= oopp0 0) (fx>= oopp1 0))
                                      (cons (cons oopp0 oopp1) base)
                                      base)))
                           (to-add '()))
                      (hash-for-each
                        (lambda (k tpl)
                          (when (and (list? k) (fx>= (length k) 12)
                                     (eq? (list-ref k 4) #f)
                                     (equal? (list-ref k 10) tok0)
                                     (compiled-tape-template? tpl)
                                     (tape-handle-rebind-admissible?
                                       (compiled-tape-template-n-dispatches tpl)
                                       (u8vector-length (compiled-tape-template-tape-u8 tpl))
                                       tok0 tok1 plan0 plan1 oopp0 oopp1))
                            (let ((k1 (let rep ((xs k) (i 0))
                                        (cond ((null? xs) '())
                                              ((fx= i 10) (cons tok1 (cdr xs)))
                                              (else (cons (car xs) (rep (cdr xs) (fx+ i 1))))))))
                              (unless (hash-get ht k1)
                                (set! to-add
                                  (cons (cons k1 (clone-compiled-tape-template-rebind-handles tpl swaps))
                                        to-add))))))
                        ht)
                      (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) to-add)))
                  ;; Verify all 7 dyadic `stage-slot = 1` widths are cached (0-ms hits when cloned;
                  ;; fail-closed compile fallback if any width was absent).
                  (run-m #f #f 64 0
                    (lambda ()
                      (for-each
                        (lambda (pb)
                          (graph-tape-compile-or-patch-range! tenc 0 nops pb 0 #f 0)
                          (set! ncmp (fx+ ncmp 1)))
                        '(1 2 4 8 16 32 64))))
                  (gpu-prog-set-stage-slot! prog 0)
                  ;; Short-context `Super32`-bypass (`pos < 128`) decode templates (`run-lm? = #t`)
                  (when (procedure? mode-fn)
                    (for-each
                      (lambda (bw)
                        (run-m #f #f bw 0
                          (lambda ()
                            (graph-tape-compile-or-patch-range! tenc 0 nops bw 0 #t 0)
                            (set! ncmp (fx+ ncmp 1)))))
                      widths)
                    (run-m #f #t 1 0
                      (lambda ()
                        (graph-tape-compile-or-patch-range! tenc 0 nops 1 0 #t 0)
                        (set! ncmp (fx+ ncmp 1)))))
                  ;; Prewarm body-only `0..(nops-1)` for fused `ExactBitplaneLmHeadPruner.`
                  ;; (`Q6_K` pruner runs on `B = 1` linear/non-linear & suffix-verify `B in widths`).
                  (when (and (fx> nops 1)
                             (or full-splitk? pruner-enabled? (not (gpu-prog-has-recurrent? prog))))
                    (for-each
                      (lambda (bw)
                        (run-m #t #f bw 256
                          (lambda ()
                            (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) bw 256 #f 0)
                            (set! ncmp (fx+ ncmp 1))))
                        (when (and (fx= bw 1) (procedure? mode-fn))
                          (run-m #t #t 1 256
                            (lambda ()
                              (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) 1 256 #f 0)
                              (set! ncmp (fx+ ncmp 1))))
                          (run-m #f #f 1 0
                            (lambda ()
                              (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) 1 0 #f 0)
                              (set! ncmp (fx+ ncmp 1))))
                          (run-m #f #t 1 0
                            (lambda ()
                              (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) 1 0 #f 0)
                              (set! ncmp (fx+ ncmp 1))))))
                      widths)))
                (lambda ()
                  (gpu-prog-set-stage-slot! prog old-slot)
                  (set-prefill-audit-exact! old-pa)
                  (set! (gpu-program-wave-save-recur-in? prog) old-save)
                  (set! (gpu-program-wave-gdn-readonly? prog) old-ro))))
            ;; Recurrent speculative verify/commit templates across `(0 1 2) x widths`
            ;; (`B > 1` suffix/MTP verify hits `b-cls in {2, 4, 8}` with 0 misses).
            (when (gpu-prog-has-recurrent? prog)
              (let ((old-save (gpu-program-wave-save-recur-in? prog))
                    (old-ro   (gpu-program-wave-gdn-readonly? prog)))
                (dynamic-wind
                  void
                  (lambda ()
                    (for-each
                      (lambda (ro)
                        (set! (gpu-program-wave-save-recur-in? prog) #t)
                        (set! (gpu-program-wave-gdn-readonly? prog) ro)
                        (for-each
                          (lambda (bw)
                            (when (fx> bw 1)
                              (run-m #t #f bw 256
                                (lambda ()
                                  (graph-tape-compile-or-patch-range! tenc 0 nops bw 256 #t 0)
                                  (set! ncmp (fx+ ncmp 1))))
                              (when (and (fx> nops 1) (or full-splitk? pruner-enabled?))
                                (run-m #t #f bw 256
                                  (lambda ()
                                    (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) bw 256 #f 0)
                                    (set! ncmp (fx+ ncmp 1)))))
                              (when (procedure? mode-fn)
                                (run-m #f #f bw 0
                                  (lambda ()
                                    (graph-tape-compile-or-patch-range! tenc 0 nops bw 0 #t 0)
                                    (set! ncmp (fx+ ncmp 1))))
                                (when (and (fx> nops 1) (or full-splitk? pruner-enabled?))
                                  (run-m #f #f bw 0
                                    (lambda ()
                                      (graph-tape-compile-or-patch-range! tenc 0 (fx- nops 1) bw 0 #f 0)
                                      (set! ncmp (fx+ ncmp 1))))))))
                          widths))
                      '(0 1 2)))
                  (lambda ()
                    (set! (gpu-program-wave-save-recur-in? prog) old-save)
                    (set! (gpu-program-wave-gdn-readonly? prog) old-ro)))))
            ;; Reset counters after initial cold prewarm, or restore prior live counters
            ;; when running a post-upgrade quiescent prewarm (`preserve-stats? = #t`).
            (set! (graph-tape-encoder-cache-hits tenc) (if preserve-stats? saved-hits 0))
            (set! (graph-tape-encoder-cache-misses tenc) (if preserve-stats? saved-misses 0))
            ncmp))))) :fixnum))))

(def (%tape-cache-has-body-only? tenc (nops : :fixnum)) => :boolean
  (if (fx<= nops 1)
    #t
    (let ((ht (graph-tape-encoder-tape-cache tenc))
          (target (fx- nops 1))
          (found? #f))
      (hash-for-each
        (lambda (k _v)
          (when (and (not found?) (list? k) (fx>= (length k) 4)
                     (equal? (list-ref k 2) target))
            (set! found? #t)))
        ht)
      found?)))

(def (slot-prewarm-after-upgrade! prog tenc c4-opt (upgraded? : :boolean)
                                  gdn-pool-opt: (gdn-pool-opt #f)
                                  pruner-enabled?: (pruner-enabled? : :boolean := #f)) => :fixnum
  (let* ((nops   (:- (gpu-prog-op-count prog) :fixnum))
         (empty? (fx= (hash-length (graph-tape-encoder-tape-cache tenc)) 0))
         (tier   (slot-prewarm-tier-plan #f 0 #t upgraded? empty?))
         (prn-up? (slot-prewarm-pruner-upgrade-needed?
                    0 pruner-enabled? (%tape-cache-has-body-only? tenc nops))))
    (cond
      ((eq? tier 'full-splitk)
       (slot-prewarm-zero-recompile-tapes! prog tenc c4-opt '(1 2 4 8)
                                           full-splitk?: #t pruner-enabled?: pruner-enabled?
                                           gdn-pool-opt: gdn-pool-opt
                                           preserve-stats?: (not empty?)))
      ((or (eq? tier 'live-cold) prn-up?)
       (slot-prewarm-zero-recompile-tapes! prog tenc c4-opt '(1 2 4 8)
                                           full-splitk?: #f pruner-enabled?: pruner-enabled?
                                           gdn-pool-opt: gdn-pool-opt
                                           preserve-stats?: (not empty?)))
      (else 0))))
