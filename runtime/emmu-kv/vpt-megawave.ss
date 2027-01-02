;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 VPT Mega-Wave + 0-ULP Radix Merkle Compaction + Monotone
;;; Spine-Join + Online GPU ExFold + 2-Bank Async Overlap Runtime Feature
;;; (`runtime/emmu-kv/vpt-megawave.ss`, `ADR-0110` x `REQ-EMMU-62..67`).
;;;
;;; Pure Hexagonal Yuanxu DI:
;;;   - Zero hardcoded model names or layer counts.
;;;   - Zero static imports of unselected sibling `./runtime/` modules.
;;;   - Directly drives real Apple Silicon Metal 3 VPT Mega-Wave kernels
;;;     (`kont_metal_vpt_dispatch_megawave_slc_async` + `kont_metal_vpt_online_exfold_slc_update`
;;;      + `kont_metal_vpt_await_cb`) overlapped asynchronously with TDP-paced
;;;     4 E-Core `ATTN-3` Stage-0 workers via `dynamic-wave-execute-tdp-paced-fanout!`.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export +vpt-megawave-cap-merkle-4096+
        +vpt-megawave-cap-spine-join+
        +vpt-megawave-cap-metal3+
        +vpt-megawave-cap-online-exfold+
        vpt-megawave-caps
        emmu-has-vpt-megawave?
        vpt-megawave-engine
        vpt-megawave-engine?
        vpt-megawave-engine-n-layers
        vpt-megawave-engine-n-experts
        vpt-megawave-engine-hidden-dim
        vpt-megawave-engine-sparse-ffn-dim
        vpt-megawave-engine-shared-ffn-dim
        vpt-megawave-engine-max-batch
        vpt-megawave-engine-top-k
        vpt-megawave-engine-weight-bytes
        open-vpt-megawave-engine!
        close-vpt-megawave-engine!
        vpt-megawave-submit-receipt
        vpt-megawave-submit-receipt?
        vpt-megawave-submit-receipt-slot
        vpt-megawave-submit-receipt-epoch
        vpt-megawave-submit-receipt-b-logical
        vpt-megawave-submit-receipt-b-unique
        vpt-megawave-submit-receipt-saved-tokens
        vpt-megawave-submit-receipt-unique-prot-cnt
        submit-vpt-megawave-async!
        vpt-megawave-await-result
        vpt-megawave-await-result?
        vpt-megawave-await-result-gpu-ms
        vpt-megawave-await-result-eff-tok-per-sec
        vpt-megawave-await-result-b-logical
        vpt-megawave-await-result-b-unique
        vpt-megawave-await-result-prot-bypasses
        vpt-megawave-await-result-unprot-bypasses
        vpt-megawave-await-result-nan-count
        await-vpt-megawave!
        refresh-vpt-online-exfold-slc!
        execute-vpt-megawave-2bank-overlapped-fanout!)

(def +vpt-megawave-cap-merkle-4096+   1)
(def +vpt-megawave-cap-spine-join+    2)
(def +vpt-megawave-cap-metal3+   4)
(def +vpt-megawave-cap-online-exfold+ 8)

(def (vpt-megawave-caps) => :fixnum
  (:- (vpt-megawave-cap-mask) :fixnum))

(def (emmu-has-vpt-megawave?) => :boolean
  (= (bitwise-and (vpt-megawave-caps) 15) 15))

(defstruct vpt-megawave-engine
  (handle-box
   (n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (hidden-dim     : :fixnum)
   (sparse-ffn-dim : :fixnum)
   (shared-ffn-dim : :fixnum)
   (max-batch      : :fixnum)
   (top-k          : :fixnum)
   (weight-bytes   : :integer))
  transparent: #t)

(def (open-vpt-megawave-engine! (n-layers : :fixnum)
                                (n-experts : :fixnum)
                                (hidden-dim : :fixnum)
                                (sparse-ffn-dim : :fixnum)
                                (shared-ffn-dim : :fixnum)
                                (max-batch : :fixnum)
                                (top-k : :fixnum)
                                (ram-budget-mib : :fixnum := 256)
                                (min-headroom-mib : :fixnum := 2048))
  (let ((h (vpt-megawave-open
             n-layers n-experts hidden-dim sparse-ffn-dim shared-ffn-dim
             max-batch top-k ram-budget-mib min-headroom-mib)))
    (if (= h 0)
      #f
      (make-vpt-megawave-engine
        (make-atomic-box h) n-layers n-experts hidden-dim sparse-ffn-dim shared-ffn-dim
        max-batch top-k (vpt-megawave-weight-bytes h)))))

(def (close-vpt-megawave-engine! (eng :~ vpt-megawave-engine?)) => :void
  (let* ((bx (vpt-megawave-engine-handle-box eng))
         (h  (atomic-box-swap! bx 0 (memory-order acquire-release))))
    (when (and (integer? h) (> h 0))
      (vpt-megawave-close! h))))

(defstruct vpt-megawave-submit-receipt
  ((slot            : :fixnum)
   (epoch           : :integer)
   (b-logical       : :fixnum)
   (b-unique        : :fixnum)
   (saved-tokens    : :fixnum)
   (unique-prot-cnt : :fixnum))
  transparent: #t)

(def (submit-vpt-megawave-async! (eng :~ vpt-megawave-engine?)
                                 (x-logical :~ f32vector?)
                                 (tokens :~ u32vector?)
                                 (req-domains :~ u32vector?)
                                 (req-policy-seals :~ u64vector?)
                                 (logical-spine-bits :~ u32vector?)
                                 (logical-surprisal :~ f32vector?)
                                 (n-reqs : :fixnum)
                                 (seq-len : :fixnum)
                                 (layer-start : :fixnum)
                                 (layer-count : :fixnum)
                                 (tenant-domain : :fixnum)
                                 (epoch : :integer)
                                 waves-fused:    (waves-fused : :fixnum := 1)
                                 group-cap:      (group-cap : :fixnum := 256)
                                 bypass-tau-bps: (bypass-tau-bps : :fixnum := 0)
                                 tau-fold-bps:   (tau-fold-bps : :fixnum := 0)
                                 cold-tail-max:  (cold-tail-max : :fixnum := 2)
                                 min-hot-tokens: (min-hot-tokens : :fixnum := 6)
                                 merkle-compact?: (merkle? : :boolean := #t)
                                 serpentine-slc?: (serp? : :boolean := #t)
                                 ws-shuf?:        (shuf? : :boolean := #t))
  (let ((h (atomic-box-ref (vpt-megawave-engine-handle-box eng) (memory-order acquire))))
    (if (= h 0)
      #f
      (let* ((slot  (bitwise-and epoch 1))
             (flags (+ (if merkle? 1 0) (if serp? 2 0) (if shuf? 4 0)))
             (cfg   (make-u32vector 13 0))
             (st4   (make-u32vector 4 0)))
        (u32vector-set! cfg 0  slot)
        (u32vector-set! cfg 1  n-reqs)
        (u32vector-set! cfg 2  seq-len)
        (u32vector-set! cfg 3  layer-start)
        (u32vector-set! cfg 4  layer-count)
        (u32vector-set! cfg 5  waves-fused)
        (u32vector-set! cfg 6  group-cap)
        (u32vector-set! cfg 7  bypass-tau-bps)
        (u32vector-set! cfg 8  tau-fold-bps)
        (u32vector-set! cfg 9  cold-tail-max)
        (u32vector-set! cfg 10 min-hot-tokens)
        (u32vector-set! cfg 11 flags)
        (u32vector-set! cfg 12 tenant-domain)
        (let ((ok (vpt-megawave-submit-async!
                    h x-logical tokens req-domains req-policy-seals
                    logical-spine-bits logical-surprisal cfg epoch st4)))
          (if (fx= ok 1)
            (make-vpt-megawave-submit-receipt
              slot epoch
              (u32vector-ref st4 0) (u32vector-ref st4 1)
              (u32vector-ref st4 2) (u32vector-ref st4 3))
            #f))))))

(defstruct vpt-megawave-await-result
  ((gpu-ms          : :flonum)
   (eff-tok-per-sec : :flonum)
   (b-logical       : :fixnum)
   (b-unique        : :fixnum)
   (prot-bypasses   : :fixnum)
   (unprot-bypasses : :fixnum)
   (nan-count       : :fixnum))
  transparent: #t)

(def (await-vpt-megawave! (eng :~ vpt-megawave-engine?)
                          (slot : :fixnum)
                          (expected-domain : :fixnum)
                          (y-logical-out :~ f32vector?))
  (let ((h (atomic-box-ref (vpt-megawave-engine-handle-box eng) (memory-order acquire))))
    (if (= h 0)
      #f
      (let ((m2 (make-f64vector 2 0.0))
            (c5 (make-u32vector 5 0)))
        (let ((ok (vpt-megawave-await! h slot expected-domain y-logical-out m2 c5)))
          (if (fx= ok 1)
            (make-vpt-megawave-await-result
              (f64vector-ref m2 0) (f64vector-ref m2 1)
              (u32vector-ref c5 0) (u32vector-ref c5 1)
              (u32vector-ref c5 2) (u32vector-ref c5 3)
              (u32vector-ref c5 4))
            #f))))))

(def (refresh-vpt-online-exfold-slc! (eng :~ vpt-megawave-engine?)
                                     (slot : :fixnum)
                                     (layer-start : :fixnum)
                                     (layer-count : :fixnum)
                                     max-slc-pinned:   (max-pin : :fixnum := 12)
                                     expert-bytes:     (exp-b : :integer := 1572864)
                                     slc-budget-bytes: (slc-b : :integer := 18874368)
                                     slc-total-bytes:  (slc-t : :integer := 25165824)
                                     min-cos-bps:      (min-cos : :fixnum := 8500))
  (let ((h (atomic-box-ref (vpt-megawave-engine-handle-box eng) (memory-order acquire))))
    (if (= h 0)
      #f
      (let* ((ms1 (make-f64vector 1 0.0))
             (ok  (vpt-megawave-refresh-exfold!
                    h slot layer-start layer-count
                    max-pin exp-b slc-b slc-t min-cos ms1)))
        (if (fx= ok 1)
          (f64vector-ref ms1 0)
          #f)))))

;; True Zero-Bubble 2-Bank Async Metal 3 VPT Mega-Wave || 4 E-Core TDP-Paced Stage-0 Overlap:
;;   Executes `n-waves` back-to-back waves on disjoint UMA banks `epoch & 1` while running
;;   `stage0-fn` (e.g. 4 E-Core `ATTN-3` Head-Role Split GQA via `dynamic-wave-execute-tdp-paced-fanout!`)
;;   concurrently while Metal 3 GPU is in-flight! Optionally triggers autonomous Online GPU
;;   ExFold + SLC refresh after Wave 0 (`0 B` offline table).
;;   Returns `(values results-list online-exfold-ms wall-ms)`.
(def (execute-vpt-megawave-2bank-overlapped-fanout!
       (eng :~ vpt-megawave-engine?)
       (n-waves : :fixnum)
       (x-logical :~ f32vector?)
       (tokens :~ u32vector?)
       (req-domains :~ u32vector?)
       (req-policy-seals :~ u64vector?)
       (logical-spine-bits :~ u32vector?)
       (logical-surprisal :~ f32vector?)
       (y-logical-out :~ f32vector?)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (layer-start : :fixnum)
       (layer-count : :fixnum)
       (tenant-domain : :fixnum)
       stage0-fn:       (stage0-fn #f)
       base-epoch:      (base-epoch : :integer := 0)
       waves-fused:     (waves-fused : :fixnum := 1)
       group-cap:       (group-cap : :fixnum := 256)
       bypass-tau-bps:  (bypass-tau-bps : :fixnum := 0)
       tau-fold-bps:    (tau-fold-bps : :fixnum := 0)
       cold-tail-max:   (cold-tail-max : :fixnum := 2)
       min-hot-tokens:  (min-hot-tokens : :fixnum := 6)
       merkle-compact?: (merkle? : :boolean := #t)
       serpentine-slc?: (serp? : :boolean := #t)
       online-exfold?:  (online-exfold? : :boolean := #f))
  (when (fx<= n-waves 0)
    (error "execute-vpt-megawave-2bank-overlapped-fanout!: n-waves must be > 0" n-waves))
  (let ((t0 (host-clock-now-s))
        (exfold-ms 0.0)
        (results '())
        (prev-rcpt #f))
    (let lp ((w 0))
      (when (fx< w n-waves)
        (let* ((ep   (+ base-epoch w))
               (rcpt (submit-vpt-megawave-async!
                       eng x-logical tokens req-domains req-policy-seals
                       logical-spine-bits logical-surprisal
                       n-reqs seq-len layer-start layer-count tenant-domain ep
                       waves-fused: waves-fused group-cap: group-cap
                       bypass-tau-bps: bypass-tau-bps tau-fold-bps: tau-fold-bps
                       cold-tail-max: cold-tail-max min-hot-tokens: min-hot-tokens
                       merkle-compact?: merkle? serpentine-slc?: serp?)))
          (unless rcpt
            (error "execute-vpt-megawave-2bank-overlapped-fanout!: submit failed" w ep))
          ;; While Metal 3 CB[w] is executing asynchronously on GPU bank[ep & 1],
          ;; run CPU 4 E-Core Stage-0 concurrently AND await previous bank[(ep-1) & 1]!
          (when stage0-fn
            (stage0-fn w))
          (when prev-rcpt
            (let ((res (await-vpt-megawave!
                         eng (vpt-megawave-submit-receipt-slot prev-rcpt)
                         tenant-domain y-logical-out)))
              (unless res
                (error "execute-vpt-megawave-2bank-overlapped-fanout!: await prev failed" w))
              (set! results (cons res results))
              (when (and online-exfold? (fx= w 1))
                (let ((ems (refresh-vpt-online-exfold-slc!
                             eng (vpt-megawave-submit-receipt-slot prev-rcpt)
                             layer-start layer-count)))
                  (when ems (set! exfold-ms ems))))))
          (set! prev-rcpt rcpt)
          (lp (fx+ w 1)))))
    ;; Drain final in-flight bank
    (when prev-rcpt
      (let ((res (await-vpt-megawave!
                   eng (vpt-megawave-submit-receipt-slot prev-rcpt)
                   tenant-domain y-logical-out)))
        (unless res
          (error "execute-vpt-megawave-2bank-overlapped-fanout!: final await failed"))
        (set! results (cons res results))
        (when (and online-exfold? (fx= n-waves 1))
          (let ((ems (refresh-vpt-online-exfold-slc!
                       eng (vpt-megawave-submit-receipt-slot prev-rcpt)
                       layer-start layer-count)))
            (when ems (set! exfold-ms ems))))))
    (let ((wall-ms (* 1000.0 (- (host-clock-now-s) t0))))
      (values (reverse results) exfold-ms wall-ms))))
