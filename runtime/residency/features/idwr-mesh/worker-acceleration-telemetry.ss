;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bounded Worker-to-Coordinator Acceleration Telemetry Codec
;;; (`runtime/residency/features/idwr-mesh/worker-acceleration-telemetry.ss`).
;;;
;;; Collects active rewriter layers, strict 0-ULP Certified Super32 silicon
;;; block-skip stats, in-silicon LogitEntropySensor readings, EntropyTreeGovernor
;;; BPAT/throttle metrics, TraceJitWaveBridge cartridge counts, and background
;;; weight PTE wiring progress into a strictly bounded (`<= 4096 B`) UTF-8 JSON
;;; payload carried piggybacked on the stream-done RPC frame (zero extra TCP
;;; round-trips; lock-free read at `/v1/telemetry`).

(import :std/encoding/json
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 telemetry-snapshot-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor? entropy-governor-stats)
        (only-in :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-layers
                 c4-rewriter-stack-active-certified-super32
                 c4-rewriter-stack-active-logit-entropy-sensor
                 c4-rewriter-stack-active-holographic-moe-corouter)
        (only-in :tao3k/kontinuum/runtime/decode/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-stats
                 certified-super32-bank-read-silicon-stats!)
        (only-in :tao3k/kontinuum/runtime/decode/holographic-moe-corouter
                 holographic-moe-corouter? holographic-moe-corouter-stats)
        (only-in :tao3k/kontinuum/runtime/decode/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-stats)
        (only-in :tao3k/kontinuum/runtime/decode/entropy-certificate-bridge
                 entropy-certificate-bridge? entropy-certificate-bridge-stats)
        (only-in :tao3k/kontinuum/runtime/decode/trace-jit-wave-bridge
                 trace-jit-wave-bridge? trace-jit-bridge-stats)
        (only-in :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
                 graph-tape-encoder? graph-tape-encoder-cache-hits graph-tape-encoder-cache-misses)
        (only-in "slot-spine-slab-ledger.ss"
                 slot-spine-slab-ledger? slot-spine-slab-ledger-stats))

(export
  worker-collect-acceleration-json
  worker-decode-acceleration-json
  worker-accel-telemetry-fault-count
  reset-worker-accel-telemetry-fault-count!)

(def %worker-accel-telem-faults (make-atomic-fxbox 0))
(def (worker-accel-telemetry-fault-count) => :fixnum
  (atomic-fxbox-ref %worker-accel-telem-faults (memory-order acquire)))
(def (reset-worker-accel-telemetry-fault-count!) => :void
  (atomic-fxbox-set! %worker-accel-telem-faults 0 (memory-order release))
  (void))

(def %telem-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%alist-ref al k default)
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) default)))

(def (%round2 x)
  (if (and (real? x) (finite? x))
    (/ (round (* (exact->inexact x) 100.0)) 100.0)
    0.0))

(def (worker-collect-acceleration-json c4-opt tjit-opt egov-opt
                                       (advised-mb : :fixnum)
                                       (total-mb : :fixnum)
                                       (cursor-mb : :fixnum := -1)
                                       (resumes : :fixnum := 0)
                                       (cbridge-opt #f)
                                       (swap-mb : :fixnum := 0)
                                       (pressure : :fixnum := 0)
                                       (tenc-opt #f)
                                       (nf-opt #f)
                                       (rl-opt #f)
                                       (tl-opt #f))
  => :u8vector
  (let* ((layers (if (c4-rewriter-stack? c4-opt)
                   (map symbol->string (c4-rewriter-stack-active-layers c4-opt))
                   '()))
         (cs32   (and (c4-rewriter-stack? c4-opt)
                      (c4-rewriter-stack-active-certified-super32 c4-opt)))
         (sens   (and (c4-rewriter-stack? c4-opt)
                      (c4-rewriter-stack-active-logit-entropy-sensor c4-opt)))
         (hcr    (and (c4-rewriter-stack? c4-opt)
                      (c4-rewriter-stack-active-holographic-moe-corouter c4-opt)))
         (hw-sk  0)
         (hw-ev  0)
         (hw-an  0)
         (cs32-h (if (certified-super32-bank? cs32)
                   (let ((st (certified-super32-bank-stats cs32)))
                     (let-values (((sk ev an) (certified-super32-bank-read-silicon-stats! cs32)))
                       (set! hw-sk sk)
                       (set! hw-ev ev)
                       (set! hw-an an)
                       (hash ("certificate" (symbol->string (%alist-ref st 'certificate 'zero-ulp)))
                             ("global_layers" (%alist-ref st 'global-layers 0))
                             ("rewritten_waves" (%alist-ref st 'rewritten-waves 0))
                             ("bypass_waves" (%alist-ref st 'bypass-waves 0))
                             ("hw_skipped_blocks" sk)
                             ("hw_eval_blocks" ev)
                             ("hw_anchor_blocks" an))))
                   #f))
         (sens-h (if (logit-entropy-sensor? sens)
                   (let ((st (logit-entropy-sensor-stats sens)))
                     (hash ("gpu_waves_sensed" (%alist-ref st 'gpu-waves-sensed 0))
                           ("gpu_spike_rows" (%alist-ref st 'gpu-spike-rows 0))
                           ("gpu_calm_rows" (%alist-ref st 'gpu-calm-rows 0))
                           ("fresh_polls" (%alist-ref st 'fresh-polls 0))
                           ("stale_skips" (%alist-ref st 'stale-skips 0))
                           ("last_wave_spine_h" (%round2 (%alist-ref st 'last-wave-spine-h 0.0)))
                           ("last_wave_min_margin" (%round2 (%alist-ref st 'last-wave-min-margin 0.0)))))
                   #f))
         (gov-h  (if (entropy-tree-governor? egov-opt)
                   (let ((st (entropy-governor-stats egov-opt)))
                     (hash ("live_h_valid" (and (%alist-ref st 'live-h-valid? #f) #t))
                           ("live_h_ewma" (%round2 (%alist-ref st 'live-h-ewma 0.0)))
                           ("live_h_throttles" (%alist-ref st 'live-h-throttles 0))
                           ("bpat_gb" (%round2 (%alist-ref st 'bpat-gb 0.0)))
                           ("bpat_reduction_x" (%round2 (%alist-ref st 'bpat-reduction-x 1.0)))))
                   #f))
         (tjit-h (if (trace-jit-wave-bridge? tjit-opt)
                   (let ((st (trace-jit-bridge-stats tjit-opt)))
                     (hash ("active_cartridges" (%alist-ref st 'active-cartridges 0))
                           ("live_hits" (%alist-ref st 'live-hits 0))
                           ("live_draft_acc" (%alist-ref st 'live-draft-acc 0))
                           ("spans_promoted" (%alist-ref st 'spans-promoted 0))))
                   #f))
         (holo-h (if (holographic-moe-corouter? hcr)
                   (let ((st (holographic-moe-corouter-stats hcr)))
                     (hash ("n_moe_layers" (%alist-ref st 'n-moe-layers 0))
                           ("holo_coords" (%alist-ref st 'holo-coord-count 0))
                           ("mask_uploads" (%alist-ref st 'mask-uploads 0))
                           ("slc_ring_clears" (%alist-ref st 'slc-ring-clears 0))
                           ("emitted_dispatches" (%alist-ref st 'emitted-dispatches 0))
                           ("hw_raw_unique" (%alist-ref st 'hw-raw-unique 0))
                           ("hw_kept_unique" (%alist-ref st 'hw-kept-unique 0))
                           ("hw_holo_kept" (%alist-ref st 'hw-holo-kept 0))
                           ("hw_slc_ring_kept" (%alist-ref st 'hw-slc-ring-kept 0))))
                   #f))
         (cmor-h (if (entropy-certificate-bridge? cbridge-opt)
                   (let ((st (entropy-certificate-bridge-stats cbridge-opt)))
                     (hash ("effective_cert" (symbol->string (%alist-ref st 'effective-cert 'zero-ulp-exact)))
                           ("floor_cert" (symbol->string (%alist-ref st 'floor-cert 'bounded-kl)))
                           ("span_guard_cert" (symbol->string (%alist-ref st 'span-guard-cert 'zero-ulp-exact)))
                           ("protected_span" (and (%alist-ref st 'protected-span? #f) #t))
                           ("morph_count" (%alist-ref st 'morph-count 0))
                           ("tighten_count" (%alist-ref st 'tighten-count 0))
                           ("relax_count" (%alist-ref st 'relax-count 0))
                           ("tape_promos" (%alist-ref st 'tape-promos 0))
                           ("margin_snaps" (%alist-ref st 'margin-snaps 0))
                           ("span_snaps" (%alist-ref st 'span-snaps 0))
                           ("slab_sync_count" (%alist-ref st 'slab-sync-count 0))
                           ("dual_parity" (and (%alist-ref st 'dual-parity? #t) #t))
                           ("tri_parity" (and (%alist-ref st 'tri-parity? #t) #t))))
                   #f))
         (eff-cur (if (fx>= cursor-mb 0) cursor-mb advised-mb))
         (wire-h (hash ("advised_mb" advised-mb)
                       ("total_mb" total-mb)
                       ("cursor_mb" eff-cur)
                       ("resumes" resumes)))
         (swap-h (hash ("swap_mb" (fxmax 0 swap-mb))
                       ("pressure" (fxmax 0 pressure))))
         (tape-h (if (graph-tape-encoder? tenc-opt)
                   (let* ((h   (graph-tape-encoder-cache-hits tenc-opt))
                          (m   (graph-tape-encoder-cache-misses tenc-opt))
                          (tot (fx+ h m))
                          (pct (if (fx> tot 0) (%round2 (fl/ (fl* (exact->inexact h) 100.0) (exact->inexact tot))) 100.0)))
                     (hash ("hits" h) ("misses" m) ("hit_rate_pct" pct)))
                   #f))
         (nf-h   (if (and (vector? nf-opt) (fx>= (vector-length nf-opt) 11))
                   (hash ("trigger" (symbol->string (vector-ref nf-opt 10)))
                         ("lanes" (vector-ref nf-opt 3))
                         ("bpat_gb" (%round2 (vector-ref nf-opt 4)))
                         ("bpat_reduction_x" (%round2 (vector-ref nf-opt 5)))
                         ("reused_live_root" (and (vector-ref nf-opt 6) #t))
                         ("re_prefill_tokens" (vector-ref nf-opt 7)))
                   #f))
         (sl-h   (if (slot-spine-slab-ledger? rl-opt)
                   (let ((st (slot-spine-slab-ledger-stats rl-opt)))
                     (hash ("branches_tracked" (%alist-ref st 'branches-tracked 0))
                           ("max_branches" (%alist-ref st 'max-branches 16))
                           ("lcp_hits" (%alist-ref st 'lcp-hits 0))
                           ("cross_scope_rejects" (%alist-ref st 'cross-scope-rejects 0))
                           ("cross_scope_hits" (%alist-ref st 'cross-scope-hits 0))
                           ("evictions" (%alist-ref st 'evictions 0))
                           ("anchors_pinned" (%alist-ref st 'anchors-pinned 0))
                           ("slab_count" (%alist-ref st 'slab-count 0))
                           ("slab_host_mb" (%round2 (%alist-ref st 'slab-host-mb 0.0)))
                           ("slab_spills" (%alist-ref st 'slab-spills 0))
                           ("slab_restores" (%alist-ref st 'slab-restores 0))
                           ("slab_tokens_saved" (%alist-ref st 'slab-tokens-saved 0))
                           ("slab_zero_drift_certified" (%alist-ref st 'slab-zero-drift-certified 0))
                           ("slab_drift_rejects" (%alist-ref st 'slab-drift-rejects 0))
                           ("stratum_boundaries_projected" (%alist-ref st 'stratum-boundaries-projected 0))))
                   #f))
         (tl-h   (if (and (pair? tl-opt) (pair? (car tl-opt)))
                   (hash ("sediment_hydrates" (%alist-ref tl-opt 'nd13-sediment-hydrates 0))
                         ("sediment_saves" (%alist-ref tl-opt 'nd13-sediment-saves 0))
                         ("stale_evictions" (%alist-ref tl-opt 'nd13-stale-evictions 0))
                         ("markov_prefetches" (%alist-ref tl-opt 'nd13-markov-prefetches 0))
                         ("markov_advised_slices" (%alist-ref tl-opt 'nd13-markov-advised-slices 0))
                         ("rectification_epoch" (%alist-ref tl-opt 'rectification-epoch 1))
                         ("rectified_tombstones" (%alist-ref tl-opt 'rectified-tombstones 0))
                         ("zombie_rejects" (%alist-ref tl-opt 'zombie-rejects 0))
                         ("mrr_imports" (%alist-ref tl-opt 'mrr-imports 0))
                         ("active_cert_rank" (%alist-ref tl-opt 'nd13-active-cert-rank 2)))
                   #f))
         (root   (hash ("active_layers" layers)
                       ("weight_wiring" wire-h)
                       ("swap_guard" swap-h))))
    (when cs32-h (hash-put! root "certified_super32" cs32-h))
    (when sens-h (hash-put! root "entropy_sensor" sens-h))
    (when gov-h  (hash-put! root "entropy_governor" gov-h))
    (when tjit-h (hash-put! root "trace_jit" tjit-h))
    (when holo-h (hash-put! root "holographic_moe" holo-h))
    (when tape-h (hash-put! root "tape_cache" tape-h))
    (when cmor-h (hash-put! root "certificate_morph" cmor-h))
    (when nf-h   (hash-put! root "natural_fork" nf-h))
    (when sl-h   (hash-put! root "spine_slab_ledger" sl-h))
    (when tl-h   (hash-put! root "topic_lifecycle" tl-h))
    (let ((bytes (json->u8vector root)))
      (if (telemetry-snapshot-admissible?
            (u8vector-length bytes) advised-mb total-mb hw-sk hw-ev hw-an)
        bytes
        (make-u8vector 0)))))

(def (worker-decode-acceleration-json raw-u8)
  (if (or (not (u8vector? raw-u8)) (fx<= (u8vector-length raw-u8) 0))
    #f
    (with-catch
      (lambda (_e)
        (atomic-fxbox-fetch-add! %worker-accel-telem-faults 1 (memory-order relaxed))
        #f)
      (lambda ()
        (let ((obj (string->json (utf8->string raw-u8) %telem-read-opts)))
          (if (hash-table? obj) obj #f))))))
