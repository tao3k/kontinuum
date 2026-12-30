;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Graph Pure-Scheme GPU Program & Execution State (`runtime/wavefront/device-program.ss`).
;;; Feature: 'blind-device-tape-actuator | Impl: 'zero-graph-pure-scheme-ir-and-blind-tape-ffi
;;; Owns buffers, dtypes, ops, KV/recurrent snapshots, PSO caches, PLE lookup & wave cursors;
;;; talks to hardware only via `BlindGpuDeviceCap.` (`alloc/read/write/copy/pso/submit_tape`).

(import (only-in :clan/poo/object .@)
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! pack-gpu-dispatch-256b!
                 pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!)
        (only-in :tao3k/kontinuum/std/contracts/decision-head-device-capability
                 make-decision-head-device-program-capability
                 register-decision-head-device-program-capability!)
        (only-in :tao3k/kontinuum/std/contracts/gpu-prog-staging-capability
                 make-gpu-prog-staging-capability
                 register-gpu-prog-staging-capability!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 active-execution-platform)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-drain!
                 host-wake-pipe-wait-input! host-wake-pipe-close!
                 host-device-foreign-handle?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count
                 actor-staging-stripe-bounds)
        "gguf-mmap-store.ss"
        "ple-host-gather.ss"
        "unified-wave-compiler.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  ;; Pure-Scheme op-kind constants (ZERO C enum coupling!)
  +mg-none-buf+ +mg-none-w+
  +mg-op-embed+ +mg-op-rmsnorm+ +mg-op-rmsnorm-add+ +mg-op-merge-norm-scale+
  +mg-op-linear+ +mg-op-glu-linear+ +mg-op-qkv-prep+ +mg-op-gqa-attn+
  +mg-op-router-topk+ +mg-op-moe-gu+ +mg-op-moe-down-acc+ +mg-op-shexp-down-add+
  +mg-op-hc-group-rmsnorm+ +mg-op-hc-down-inject+ +mg-op-hc-up-mix+ +mg-op-hc-post-inject+
  +mg-op-ple-gate-conv+ +mg-op-gdn-conv-silu+ +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+
  +mg-op-lm-head-argmax+ +mg-op-residual-add+ +mg-op-broadcast-concat+
  ;; Pure-Scheme blind tape constants (match `kont_gpu_dispatch.h` 1:1)
  +dev-disp-bytes+ +dev-disp-tg+ +dev-disp-threads+ +dev-disp-indirect+
  +dev-disp-blit-copy+ +dev-disp-blit-zero+ +dev-disp-use-weights+
  +dev-buf-device+ +dev-buf-weight+ +dev-buf-dummy+
  ;; Program lifecycle & builder API
  (struct-out gpu-program)
  gpu-prog-create
  gpu-prog-close!
  gpu-prog-reset!
  gpu-prog-alloc-buf!
  gpu-prog-alloc-decode-buf!
  gpu-prog-alloc-raw-buf!
  +default-lean-batch-cap+
  current-gpu-prog-initial-batch-cap
  gpu-prog-free-buf!
  gpu-prog-bind-weight! gpu-prog-bind-file-slice! gpu-prog-bind-file-shared-slice! gpu-prog-unbind-weight-slice!
  gpu-prog-record-weight-dtype! gpu-prog-advise-file-range! gpu-prog-set-suppress-mmap-advise! gpu-prog-evict-file-range! gpu-prog-bind-mmap-handle! gpu-prog-copy-mmap-to-buf! gpu-prog-copy-mmap-to-buf-async! gpu-prog-copy-mmap-stripes-async! gpu-prog-poll-async-io-tickets! gpu-prog-await-async-io-tickets! gpu-prog-write-handle-gpu-addr! current-gpu-prog-bind-weight-hook
  gpu-prog-bind-ple!
  gpu-prog-append-op!
  gpu-prog-set-output!
  gpu-prog-op-count
  gpu-prog-op-kind
  gpu-prog-read-op
  gpu-prog-copy-buf! gpu-prog-copy-buf-async! gpu-prog-batch-cap
  gpu-prog-ensure-batch-capacity! gpu-prog-ensure-moe-tmp-bytes! gpu-prog-trim-scratch!
  ;; Direct UMA read/write/tape primitives
  gpu-prog-write-u8! gpu-prog-write-u32! gpu-prog-write-f32!
  gpu-prog-read-u8! gpu-prog-read-u32! gpu-prog-read-f32!
  gpu-prog-submit-tape! gpu-prog-poll-ticket gpu-prog-wait-ticket! gpu-prog-release-tickets!
  ;; Shader library & PSO registry (100% Scheme-owned)
  gpu-prog-load-library! gpu-prog-register-amx-pso! gpu-prog-compile-pso! gpu-prog-resolve-pso!
  ;; Pure-Scheme wave state, cursors & companion wave-layer hooks
  %ensure-ops-vec! %ensure-recur-scanned! %active-toks-buf %active-plan-buf %active-oopp-buf
  gpu-prog-pos gpu-prog-set-pos! gpu-prog-max-seq gpu-prog-vocab-size
  gpu-prog-mtp-warm? gpu-prog-mark-mtp-warm!
  gpu-prog-has-recurrent? gpu-prog-has-ple? gpu-prog-wave-state!
  gpu-prog-runtime-bufs gpu-prog-buf-byte-size gpu-prog-blit-pairs!
  gpu-prog-shared-encoder-cell
  gpu-prog-shared-tape-encoder!
  gpu-prog-oopp-state-buf
  gpu-prog-layer-emuu-kv-pos
  gpu-prog-oopp-compacted?
  gpu-prog-set-oopp-compacted!
  gpu-prog-oopp-layer-meta
  gpu-prog-oopp-attn-lidx
  gpu-prog-set-oopp-layer-meta!
  gpu-prog-advance-oopp-pos!
  gpu-prog-snapshot-oopp-cursors
  gpu-prog-restore-oopp-cursors!
  gpu-prog-emuu-kv-write-epoch gpu-prog-bump-emuu-kv-write-epoch! gpu-prog-bump-emuu-kv-tail-epoch!
  gpu-prog-emuu-kv-compaction-epoch gpu-prog-bump-emuu-kv-compaction-epoch!
  gpu-prog-emuu-kv-prefix-epoch gpu-prog-bump-emuu-kv-prefix-epoch!
  gpu-prog-emuu-kv-valid-prefix-floor gpu-prog-set-emuu-kv-valid-prefix-floor! gpu-prog-invalidate-emuu-kv-from!
  gpu-prog-set-stage-slot!
  f32->u32-bits)

;; Pure-Scheme op-kind IDs
(def +mg-none-buf+             #xFFFFFFFF)
(def +mg-none-w+               -1)
(def +mg-op-embed+             0)
(def +mg-op-rmsnorm+           1)
(def +mg-op-rmsnorm-add+       2)
(def +mg-op-merge-norm-scale+  3)
(def +mg-op-linear+            4)
(def +mg-op-glu-linear+        5)
(def +mg-op-qkv-prep+          6)
(def +mg-op-gqa-attn+          7)
(def +mg-op-router-topk+       8)
(def +mg-op-moe-gu+            9)
(def +mg-op-moe-down-acc+      10)
(def +mg-op-shexp-down-add+    11)
(def +mg-op-hc-group-rmsnorm+  12)
(def +mg-op-hc-down-inject+    13)
(def +mg-op-hc-up-mix+         14)
(def +mg-op-hc-post-inject+    15)
(def +mg-op-ple-gate-conv+     16)
(def +mg-op-gdn-conv-silu+     17)
(def +mg-op-gdn-l2norm-qk+     18)
(def +mg-op-gdn-recurrence+    19)
(def +mg-op-lm-head-argmax+    20)
(def +mg-op-residual-add+      21)
(def +mg-op-broadcast-concat+  22)

;; Blind POD dispatch constants (`kont_gpu_dispatch.h`)
(def +dev-disp-bytes+     256)
(def +dev-disp-tg+        0)
(def +dev-disp-threads+   1)
(def +dev-disp-indirect+  2)
(def +dev-disp-blit-copy+   3)
(def +dev-disp-blit-zero+   4)
(def +dev-disp-use-weights+ 5)
(def +dev-buf-device+     #x00000000)
(def +dev-buf-weight+     #x10000000)
(def +dev-buf-dummy+      #x0FFFFFFF)

(def +default-lean-batch-cap+ 64)
(def +batch-scratch-cap+      (* 512 1024))
(def +emmu-kv-plan-bytes+     1120)
(def +lean-moe-tmp-bytes+     (* 4 1024 1024))
(def +max-moe-tmp-bytes+      (* 64 1024 1024))

(def +default-prefill-chunk-cap+ 2048)

;; Optional bounded-RSS initial scratch batch capacity (`#f` -> platform default 2048;
;; positive fixnum e.g. `256` cuts dirty anonymous scratch by ~500-800 MiB while
;; preserving automatic on-demand growth via `gpu-prog-ensure-batch-capacity!`).
(def current-gpu-prog-initial-batch-cap (make-parameter #f))

(def (%platform-initial-batch-cap)
  (let* ((ovr  (current-gpu-prog-initial-batch-cap))
         (plat (active-execution-platform))
         (mb   (and plat (.@ plat max-batch)))
         (base (if (and (fixnum? mb) (> mb 0)) mb +default-lean-batch-cap+)))
    (if (and (fixnum? ovr) (fx> ovr 0))
      (fxmax +default-lean-batch-cap+ (fxmin +default-prefill-chunk-cap+ (:- ovr :fixnum)))
      (max base +default-prefill-chunk-cap+))))

(def (%ensure-vec-cap! vec need (fill 0))
  (let ((len (vector-length vec)))
    (if (< need len)
      vec
      (let* ((nc (let lp ((c (max 16 len))) (if (> c need) c (lp (* c 2)))))
             (nv (make-vector nc fill)))
        (do ((i 0 (+ i 1))) ((= i len))
          (vector-set! nv i (vector-ref vec i)))
        nv))))

(def (%ensure-u32-cap vec need)
  (if (<= need (u32vector-length vec)) vec (make-u32vector need 0)))

(def (%ensure-s32-cap vec need)
  (if (<= need (s32vector-length vec)) vec (make-s32vector need 0)))

(def (%ensure-f32-cap vec need)
  (if (<= need (f32vector-length vec)) vec (make-f32vector need 0.0)))

(def (%now-ms) (* 1000.0 (host-clock-now-s)))

;; -------------------------------------------------------------------------
;; 1. Pure-Scheme `gpu-program` Struct & Tiny Blind Tape Builder
;; -------------------------------------------------------------------------

(defstruct gpu-program
  (store dev max-seq vocab-size pos
   buf-strides buf-bytes buf-kinds n-bufs
   weight-dtypes n-weights
   ops-rev ops-vec ops-dirty?
   out-logits-buf out-tok-buf out-val-buf
   ;; Scheme-owned ordinary device buffers (replacing C SPECIAL/REC_* hacks!)
   toks-buf plan-buf moe-buckets-buf moe-tmp-buf moe-tmp-bytes
   ;; Scheme-owned PSO registry
   pso-cache amx-pso-cache
   ;; Scheme-owned recurrent snapshot & saved-input buffers
   recur-scanned? recur-entries recur-gdn-qkv recur-gdn-ba
   recur-ple-h4 recur-ple-k recur-ple-v
   recur-inputs-saved? recur-snap-pos0 recur-wave-B recur-wave-toks recur-tape-cache
   wave-save-recur-in? wave-gdn-readonly? wave-t0-ms
   ;; Pure-Scheme PLE host lookup state (optional)
   ple
   ;; Reusable host scratch vectors (dynamically growable, zero alloc per steady-state wave!)
   tmp-toks-u32 tmp-plan-u8 tmp-out-u32 tmp-out-f32 tmp-bkt-u32
   shared-enc-cell
   ;; Platform-derived dynamic wave batch capacity & OOPP pyramidal compaction state
   batch-cap
   oopp-state-buf layer-emuu-kv-pos oopp-compacted? oopp-layer-meta oopp-attn-lidx tmp-oopp-pos-u32
   ;; N=2 async double-buffered staging banks (`slot 0` primary / `slot 1` alt) + max H cache
   toks-buf-alt plan-buf-alt oopp-state-buf-alt stage-slot max-moe-h has-moe? last-plan-linear?
   ;; Monotonic KV epochs + prefix-floor watermark (appended at tail for ABI!)
   emuu-kv-write-epoch emuu-kv-compaction-epoch emuu-kv-prefix-epoch emuu-kv-valid-prefix-floor)
  transparent: #t)

(def (%put-u32! u off val) (u8-put-u32-le! u off val))

(def (%write-blit-copy! tape idx src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (pack-gpu-blit-copy-256b! tape idx src-h dst-h sz src-off dst-off))

(def (%write-blit-zero! tape idx dst-h (sz 0) (dst-off 0))
  (pack-gpu-blit-zero-256b! tape idx dst-h sz dst-off))

(def (%write-compute-rec! tape idx kind pso gx gy gz bx by bz bufs imms)
  (pack-gpu-dispatch-256b! tape idx kind pso gx gy gz bx by bz bufs imms))

(def (%ensure-ops-vec! prog)
  (when (gpu-program-ops-dirty? prog)
    (set! (gpu-program-ops-vec prog) (list->vector (reverse (gpu-program-ops-rev prog))))
    (set! (gpu-program-ops-dirty? prog) #f))
  (gpu-program-ops-vec prog))

;; -------------------------------------------------------------------------
;; 3. Lifecycle, Buffer/Weight/Op Building & Direct UMA Helpers
;; -------------------------------------------------------------------------

(def (gpu-prog-create store max-seq-len)
  (let ((dev (blind-gpu-dev-create)))
    (unless dev (error "gpu-prog-create: kont_gpu_dev_create failed"))
    (let* ((init-b (%platform-initial-batch-cap))
           (p (make-gpu-program
                store dev max-seq-len 0 0
                (make-vector 256 0) (make-vector 256 0) (make-vector 256 0) 0
                (make-vector 512 0) 0
                '() '#() #t
                -1 -1 -1
                -1 -1 -1 -1 0
                (make-hash-table) (make-hash-table)
                #f '() '#() '#() -1 -1 -1
                #f 0 0 (make-s32vector init-b 0) (make-hash-table)
                #f #f 0.0
                #f
                (make-u32vector init-b 0)
                (make-u8vector +emmu-kv-plan-bytes+ 0)
                (make-u32vector init-b 0)
                (make-f32vector init-b 0.0)
                (make-u32vector 20 0)
                (create-shared-encoder-cell 'gpu-program-shared-encoder)
                init-b
                -1 (make-u32vector 64 0) #f #f '#() (make-u32vector init-b 0)
                -1 -1 -1 0 0 #f #f 1 1 1 0))
           (toks-b  (gpu-prog-alloc-raw-buf! p (* init-b 4) 0))
           (toks-b1 (gpu-prog-alloc-raw-buf! p (* init-b 4) 0))
           (plan-b  (gpu-prog-alloc-raw-buf! p +emmu-kv-plan-bytes+ 0))
           (plan-b1 (gpu-prog-alloc-raw-buf! p +emmu-kv-plan-bytes+ 0))
           (bkt-b   (gpu-prog-alloc-raw-buf! p 196608 0))
           (mtmp-b  (gpu-prog-alloc-raw-buf! p +lean-moe-tmp-bytes+ 1))
           (oopp-b  (gpu-prog-alloc-raw-buf! p 163840 0))
           (oopp-b1 (gpu-prog-alloc-raw-buf! p 163840 0)))
      (set! (gpu-program-toks-buf p) toks-b)
      (set! (gpu-program-toks-buf-alt p) toks-b1)
      (set! (gpu-program-plan-buf p) plan-b)
      (set! (gpu-program-plan-buf-alt p) plan-b1)
      (set! (gpu-program-moe-buckets-buf p) bkt-b)
      (set! (gpu-program-moe-tmp-buf p) mtmp-b)
      (set! (gpu-program-moe-tmp-bytes p) +lean-moe-tmp-bytes+)
      (set! (gpu-program-oopp-state-buf p) oopp-b)
      (set! (gpu-program-oopp-state-buf-alt p) oopp-b1)
      (%attach-gpu-prog-wake-pipe! p)
      p)))

(def (gpu-prog-shared-encoder-cell prog) (gpu-program-shared-enc-cell prog))
(def (gpu-prog-shared-tape-encoder! prog create-fn)
  (shared-encoder-cell-get-or-bind! (gpu-program-shared-enc-cell prog) create-fn))

(def +gpu-prog-mtp-warm-table+ (make-concurrent-table 16 eq? eq?-hash))
(def +gpu-prog-wake-table+ (make-concurrent-table 16 eq? eq?-hash))

(def (%attach-gpu-prog-wake-pipe! prog) => :void
  (with-catch
    (lambda (_e) (void))
    (lambda ()
      (let-values (((idev ofd) (host-wake-pipe-open)))
        (if (and (host-device-foreign-handle? idev) (fixnum? ofd) (fx>= ofd 0))
          (let ((rc (blind-gpu-dev-bind-file-range!
                      (gpu-program-dev prog) "" ofd (bitwise-ior #x0200000000000000 1))))
            (if (and (fixnum? rc) (fx= rc 0))
              (concurrent-table-set! +gpu-prog-wake-table+ prog (vector idev (make-u8vector 64 0)))
              (host-wake-pipe-close! idev)))
          (host-wake-pipe-close! idev)))))
  (void))

(def (%detach-gpu-prog-wake-pipe! prog) => :void
  (let ((wp (concurrent-table-ref +gpu-prog-wake-table+ prog #f)))
    (when wp
      (concurrent-table-delete! +gpu-prog-wake-table+ prog)
      (with-catch
        (lambda (_e) (void))
        (lambda ()
          ;; Bit 57 + bit 1: atomically detach wake_write_fd = -1 and close write fd in C.
          (blind-gpu-dev-bind-file-range!
            (gpu-program-dev prog) "" #xFFFFFFFF (bitwise-ior #x0200000000000000 3))
          (host-wake-pipe-close! (vector-ref wp 0))))))
  (void))

(def (gpu-prog-mtp-warm? prog) => :boolean
  (and prog (concurrent-table-ref +gpu-prog-mtp-warm-table+ prog #f) #t))

(def (gpu-prog-mark-mtp-warm! prog (flag : :boolean := #t)) => :void
  (when prog
    (if flag
      (concurrent-table-set! +gpu-prog-mtp-warm-table+ prog #t)
      (concurrent-table-delete! +gpu-prog-mtp-warm-table+ prog)))
  (void))

(def (gpu-prog-close! prog)
  (when (and prog (gpu-program-dev prog))
    (concurrent-table-delete! +gpu-prog-mtp-warm-table+ prog)
    (concurrent-table-delete! +gpu-prog-suppress-advise-table+ prog)
    (%detach-gpu-prog-wake-pipe! prog)
    (ple-host-binding-close! (gpu-program-ple prog))
    (shared-encoder-cell-close! (gpu-program-shared-enc-cell prog))
    (hash-clear! (gpu-program-recur-tape-cache prog))
    (blind-gpu-dev-close! (gpu-program-dev prog))
    (set! (gpu-program-dev prog) #f)))

(def (%record-buf-meta! prog id stride-bytes alloc-bytes kind)
  (let ((bs (%ensure-vec-cap! (gpu-program-buf-strides prog) id 0))
        (bb (%ensure-vec-cap! (gpu-program-buf-bytes prog)   id 0))
        (bk (%ensure-vec-cap! (gpu-program-buf-kinds prog)   id 0)))
    (set! (gpu-program-buf-strides prog) bs)
    (set! (gpu-program-buf-bytes prog)   bb)
    (set! (gpu-program-buf-kinds prog)   bk)
    (vector-set! bs id stride-bytes)
    (vector-set! bb id alloc-bytes)
    (vector-set! bk id kind)
    (when (>= id (gpu-program-n-bufs prog))
      (set! (gpu-program-n-bufs prog) (+ id 1)))))

;; Allocate raw device buffer with exact byte size (`storage-kind`: 0=shared, 1=private).
;; Raw buffers record `kind = 0` so `gpu-prog-reset!` never wipes persistent EMUU-KV slabs/arenas.
(def (gpu-prog-alloc-raw-buf! prog n-bytes (storage-kind 0))
  (let ((id (blind-gpu-dev-alloc-buf! (gpu-program-dev prog) n-bytes storage-kind)))
    (when (< id 0) (error "gpu-prog-alloc-raw-buf! failed" n-bytes storage-kind))
    (%record-buf-meta! prog id n-bytes n-bytes 0)
    id))

;; Epoch-quiesced physical buffer reclaim via zero-new-FFI `n_bytes == 0` sentinel.
(def (gpu-prog-free-buf! prog buf-id)
  (if (or (not prog) (not (gpu-program-dev prog)) (< buf-id 0))
    -1
    (let ((rc (blind-gpu-dev-alloc-buf! (gpu-program-dev prog) 0 buf-id)))
      (when (and (= rc 0) (< buf-id (vector-length (gpu-program-buf-bytes prog))))
        (vector-set! (gpu-program-buf-strides prog) buf-id 0)
        (vector-set! (gpu-program-buf-bytes prog)   buf-id 0)
        (vector-set! (gpu-program-buf-kinds prog)   buf-id 0))
      rc)))

(def (gpu-prog-batch-cap prog)
  (gpu-program-batch-cap prog))

;; Dynamically grow host/device batch capacity beyond legacy 64 ceiling without leaks.
(def (gpu-prog-ensure-batch-capacity! prog need-batch)
  (let ((cur (gpu-program-batch-cap prog)))
    (when (> need-batch cur)
      (let* ((nc (let lp ((c (max 16 cur))) (if (>= c need-batch) c (lp (* c 2)))))
             (old-toks  (gpu-program-toks-buf prog))
             (old-toks1 (gpu-program-toks-buf-alt prog))
             (new-toks  (gpu-prog-alloc-raw-buf! prog (* nc 4) 0))
             (new-toks1 (gpu-prog-alloc-raw-buf! prog (* nc 4) 0)))
        (set! (gpu-program-toks-buf prog) new-toks)
        (set! (gpu-program-toks-buf-alt prog) new-toks1)
        (when (>= old-toks 0)  (gpu-prog-free-buf! prog old-toks))
        (when (>= old-toks1 0) (gpu-prog-free-buf! prog old-toks1))
        (set! (gpu-program-recur-wave-toks prog) (%ensure-s32-cap (gpu-program-recur-wave-toks prog) nc))
        (set! (gpu-program-tmp-toks-u32 prog)    (%ensure-u32-cap (gpu-program-tmp-toks-u32 prog) nc))
        (set! (gpu-program-tmp-out-u32 prog)     (%ensure-u32-cap (gpu-program-tmp-out-u32 prog) nc))
        (set! (gpu-program-tmp-out-f32 prog)     (%ensure-f32-cap (gpu-program-tmp-out-f32 prog) nc))
        (set! (gpu-program-tmp-oopp-pos-u32 prog) (%ensure-u32-cap (gpu-program-tmp-oopp-pos-u32 prog) nc))
        (set! (gpu-program-batch-cap prog) nc)))
    (gpu-program-batch-cap prog)))

;; Grow transient private MoE grouped-tile scratch on demand (`<= 24 MiB`) so `B = 47..256`
;; prefill waves stay on fast `O(U)` expert-grouped kernels instead of falling back to `8slice_batch`.
(def (gpu-prog-ensure-moe-tmp-bytes! prog need-bytes)
  (let ((cur (gpu-program-moe-tmp-bytes prog)) (old (gpu-program-moe-tmp-buf prog)))
    (if (or (<= need-bytes cur) (> need-bytes +max-moe-tmp-bytes+)) cur
      (let ((nb (gpu-prog-alloc-raw-buf! prog need-bytes 1)))
        (set! (gpu-program-moe-tmp-buf prog) nb) (set! (gpu-program-moe-tmp-bytes prog) need-bytes)
        (when (>= old 0) (gpu-prog-free-buf! prog old)) need-bytes))))

;; Reclaim oversized transient private MoE scratch back to lean baseline under pressure.
(def (gpu-prog-trim-scratch! prog (target-bytes +lean-moe-tmp-bytes+))
  (let ((cur-bytes (gpu-program-moe-tmp-bytes prog))
        (old-buf   (gpu-program-moe-tmp-buf prog))
        (tgt       (max +lean-moe-tmp-bytes+ target-bytes)))
    (if (> cur-bytes tgt)
      (let ((nb (gpu-prog-alloc-raw-buf! prog tgt 1)))
        (set! (gpu-program-moe-tmp-buf prog) nb)
        (set! (gpu-program-moe-tmp-bytes prog) tgt)
        (when (>= old-buf 0) (gpu-prog-free-buf! prog old-buf))
        (- cur-bytes tgt))
      0)))

;; Bounded decode/verify scratch allocation (`<= +default-lean-batch-cap+` rows,
;; never multiplied by 2048-token prefill chunk cap — `ResidencySlimmingAndBatchedTopMSafety` Thm 2).
(def (gpu-prog-alloc-decode-buf! prog stride-bytes (kind 0))
  (let* ((dcap        (min (gpu-program-batch-cap prog) +default-lean-batch-cap+))
         (alloc-bytes (if (and (= kind 0) (<= stride-bytes +batch-scratch-cap+))
                        (* stride-bytes dcap)
                        stride-bytes))
         (storage     (if (= kind 2) 1 0))
         (id          (blind-gpu-dev-alloc-buf! (gpu-program-dev prog) alloc-bytes storage)))
    (when (< id 0) (error "gpu-prog-alloc-decode-buf! failed" stride-bytes kind))
    (%record-buf-meta! prog id stride-bytes alloc-bytes kind)
    id))

;; Model-level buffer allocation (`kind`: 0=scratch [x batch-cap multiplier if <=512KiB],
;; 1=shared persistent state [zeroed on reset], 2=private KV/state [zeroed on reset]).
(def (gpu-prog-alloc-buf! prog stride-bytes kind)
  (let* ((bcap        (gpu-program-batch-cap prog))
         (alloc-bytes (if (and (= kind 0) (<= stride-bytes +batch-scratch-cap+))
                        (* stride-bytes bcap)
                        stride-bytes))
         (storage     (if (= kind 2) 1 0))
         (id          (blind-gpu-dev-alloc-buf! (gpu-program-dev prog) alloc-bytes storage)))
    (when (< id 0) (error "gpu-prog-alloc-buf! failed" stride-bytes kind))
    (%record-buf-meta! prog id stride-bytes alloc-bytes kind)
    id))

(def current-gpu-prog-bind-weight-hook (make-parameter #f))
(def (gpu-prog-record-weight-dtype! prog wid gt)
  (when (>= wid 0)
    (let ((wd (%ensure-vec-cap! (gpu-program-weight-dtypes prog) wid 0)))
      (set! (gpu-program-weight-dtypes prog) wd) (vector-set! wd wid gt))
    (when (>= wid (gpu-program-n-weights prog)) (set! (gpu-program-n-weights prog) (+ wid 1)))) wid)
(def (gpu-prog-bind-weight! prog tensor-name)
  (let ((hk (current-gpu-prog-bind-weight-hook)))
    (if hk (hk prog tensor-name)
      (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
        (if (or (not path) (= nb 0)) -1
          (gpu-prog-record-weight-dtype! prog (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) path off nb) gt))))))
(def (gpu-prog-bind-file-slice! prog file-path byte-off byte-len) (if (and prog (string? file-path) (> byte-len 0)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) file-path byte-off (bitwise-ior #x4000000000000000 byte-len)) -1))
(def (gpu-prog-bind-file-shared-slice! prog file-path byte-off byte-len) (if (and prog (string? file-path) (> byte-len 0)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) file-path byte-off byte-len) -1))
(def (gpu-prog-unbind-weight-slice! prog wid) (if (and prog (>= wid 0)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) "" wid (bitwise-ior #x2000000000000000 1)) -1))
(def +gpu-prog-suppress-advise-table+ (make-concurrent-table 16 eq? eq?-hash))
(def (gpu-prog-set-suppress-mmap-advise! prog flag?)
  (when prog
    (if flag?
      (concurrent-table-set! +gpu-prog-suppress-advise-table+ prog #t)
      (concurrent-table-delete! +gpu-prog-suppress-advise-table+ prog)))
  (void))
(def (gpu-prog-advise-file-range! prog file-path byte-off byte-len)
  (cond
    ((not (and prog (string? file-path) (> byte-len 0))) -1)
    ((concurrent-table-ref +gpu-prog-suppress-advise-table+ prog #f) 0)
    (else (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) file-path byte-off (bitwise-ior #x8000000000000000 byte-len)))))
(def (gpu-prog-evict-file-range! prog file-path byte-off byte-len) (if (and prog (string? file-path) (> byte-len 0)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) file-path byte-off (bitwise-ior #x8400000000000000 byte-len)) -1))
(def (gpu-prog-write-handle-gpu-addr! prog dst-buf-id slot-idx src-handle) (if (and prog (>= dst-buf-id 0) (>= slot-idx 0)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) "" (bitwise-ior (arithmetic-shift dst-buf-id 32) (bitwise-and slot-idx #xFFFFFFFF)) (bitwise-ior #x0800000000000000 (bitwise-and src-handle #xFFFFFFFF))) -1))
(def (gpu-prog-bind-mmap-handle! prog file-path) (if (and prog (string? file-path)) (blind-gpu-dev-bind-file-range! (gpu-program-dev prog) file-path 0 #x1000000000000000) -1))
(def (gpu-prog-copy-mmap-to-buf! prog mmap-idx src-off dst-buf dst-off nb (evict-cold? #f)) (if (and prog (>= mmap-idx 0) (>= dst-buf 0)) (blind-gpu-dev-copy-buf! (gpu-program-dev prog) (bitwise-ior (if evict-cold? #xC0000000 #x80000000) mmap-idx) src-off (gpu-program-dev prog) dst-buf dst-off nb) -1))
;; Non-blocking async Direct `F_NOCACHE` `pread` submit (`bit 31 | bit 30 | bit 29`):
;; returns `(0x40000000 | slot)` immediately with ZERO Gambit SMP carrier pinning.
(def (gpu-prog-copy-mmap-to-buf-async! prog mmap-idx src-off dst-buf dst-off nb)
  (if (and prog (>= mmap-idx 0) (>= dst-buf 0) (> nb 0))
    (blind-gpu-dev-copy-buf! (gpu-program-dev prog) (bitwise-ior #xE0000000 mmap-idx) src-off (gpu-program-dev prog) dst-buf dst-off nb)
    -1))
;; Unified SSOT striped non-blocking async `F_NOCACHE` tensor submitter:
;; partitions `[src-base, src-base + tbytes)` into pairwise-disjoint NVMe stripes
;; (`stripe-sz`, default `+actor-staging-nvme-stripe-bytes+`), appending async tickets
;; (`>= #x40000000`) into `tks` starting at `n-tks` and returning the updated count.
;; Falls back synchronously ONLY if the 256-slot async ring is full or on a mock backend.
(def (gpu-prog-copy-mmap-stripes-async!
       prog (mmap-idx : :fixnum) (src-base : :integer)
       (dst-buf : :fixnum) (dst-base : :integer) (tbytes : :integer)
       (tks : :s32vector) (n-tks : :fixnum)
       (stripe-sz : :integer := +actor-staging-nvme-stripe-bytes+)) => :fixnum
  (if (or (not prog) (fx< mmap-idx 0) (fx< dst-buf 0) (<= tbytes 0))
    n-tks
    (let ((nst (actor-staging-stripe-count tbytes stripe-sz))
          (cap (s32vector-length tks))
          (cur n-tks))
      (do ((si 0 (fx+ si 1))) ((fx>= si nst))
        (let-values (((off len) (actor-staging-stripe-bounds tbytes stripe-sz si)))
          (when (> len 0)
            (let ((tk (if (fx< cur cap)
                        (gpu-prog-copy-mmap-to-buf-async!
                          prog mmap-idx (+ src-base off) dst-buf (+ dst-base off) len)
                        -1)))
              (if (and (fixnum? tk) (fx>= tk #x40000000))
                (begin
                  (s32vector-set! tks cur tk)
                  (set! cur (fx+ cur 1)))
                (let ((rc (gpu-prog-copy-mmap-to-buf!
                            prog mmap-idx (+ src-base off) dst-buf (+ dst-base off) len #t)))
                  (when (not (fx= rc 0))
                    (error "gpu-prog-copy-mmap-stripes-async!: direct stripe copy failed"
                           mmap-idx si rc))))))))
      cur)))
;; Wait-free non-blocking poll across `tickets[0..n-1]`: retires finished slots
;; to `-1` and returns `0` when all finished OK, `1` while any remain pending, `< 0` on error.
(def (gpu-prog-poll-async-io-tickets! prog (tickets : :s32vector) (n : :fixnum)) => :fixnum
  (if (or (not prog) (fx<= n 0))
    0
    (let ((dev (gpu-program-dev prog)) (pend 0) (err 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i n) (if (fx< err 0) err (if (fx> pend 0) 1 0)))
        (let ((tk (s32vector-ref tickets i)))
          (when (fx>= tk 0)
            (let ((st (blind-gpu-dev-poll-ticket dev tk)))
              (cond
                ((fx= st 1) (s32vector-set! tickets i -1))
                ((fx< st 0) (s32vector-set! tickets i -1) (when (fx= err 0) (set! err st)))
                (else (set! pend (fx+ pend 1)))))))))))

;; Cooperatively await an arbitrary vector of `N` pending async `F_NOCACHE` I/O tickets
;; without pinning Gambit SMP carriers (`check -> drain -> re-check -> wait-input!`).
;; Safe to call after partial or full retirement via `gpu-prog-poll-async-io-tickets!`.
(def (gpu-prog-await-async-io-tickets! prog (tickets : :s32vector) (n : :fixnum)) => :fixnum
  (if (or (not prog) (fx<= n 0))
    0
    (let ((dev (gpu-program-dev prog))
          (wp  (concurrent-table-ref +gpu-prog-wake-table+ prog #f))
          (err 0)
          (rem 0))
      (let ((poll-pass!
              (lambda ()
                (set! rem 0)
                (do ((i 0 (fx+ i 1))) ((fx>= i n))
                  (let ((tk (s32vector-ref tickets i)))
                    (when (fx>= tk 0)
                      (let ((st (blind-gpu-dev-poll-ticket dev tk)))
                        (cond
                          ((fx= st 1)
                           (s32vector-set! tickets i -1))
                          ((fx< st 0)
                           (s32vector-set! tickets i -1)
                           (when (fx= err 0) (set! err st)))
                          (else
                           (set! rem (fx+ rem 1)))))))))))
        (let lp ()
          (poll-pass!)
          (if (fx<= rem 0)
            err
            (begin
              (if wp
                (let ((idev (vector-ref wp 0))
                      (dbuf (vector-ref wp 1)))
                  (host-wake-pipe-drain! idev dbuf)
                  (poll-pass!)
                  (when (fx> rem 0)
                    (host-wake-pipe-wait-input! idev 0.002)))
                (host-thread-yield!))
              (lp))))))))

(def (gpu-prog-bind-ple! prog tensor-name target-buf n-heads head-dim eos-id params-u64)
  (let ((binding (make-ple-host-binding
                   (gpu-program-store prog) tensor-name target-buf
                   n-heads head-dim eos-id params-u64 (gpu-program-batch-cap prog))))
    (if (not binding) 0
      (begin (set! (gpu-program-ple prog) binding) 1))))

(def (gpu-prog-append-op! prog op-kind bufs weights u-params f-params)
  (let ((v       (make-u32vector 40 0))
        (wdts    (gpu-program-weight-dtypes prog))
        (nw      (gpu-program-n-weights prog))
        (strides (gpu-program-buf-strides prog))
        (nb      (gpu-program-n-bufs prog)))
    (u32vector-set! v 0 op-kind)
    ;; Default bufs -> +mg-none-buf+, weights -> #xFFFFFFFF
    (do ((i 0 (+ i 1))) ((= i 8))
      (u32vector-set! v (+ 1 i) +mg-none-buf+)
      (u32vector-set! v (+ 9 i) #xFFFFFFFF))
    (let lp ((xs bufs) (i 0))
      (when (and (pair? xs) (< i 8))
        (u32vector-set! v (+ 1 i) (bitwise-and (car xs) #xFFFFFFFF))
        (lp (cdr xs) (+ i 1))))
    (let lp ((xs weights) (i 0))
      (when (and (pair? xs) (< i 8))
        (let ((w (car xs)))
          (u32vector-set! v (+ 9 i) (bitwise-and w #xFFFFFFFF))
          (when (and (>= w 0) (< w nw))
            (u32vector-set! v (+ 17 i) (vector-ref wdts w))))
        (lp (cdr xs) (+ i 1))))
    (let lp ((xs u-params) (i 0))
      (when (and (pair? xs) (< i 8))
        (u32vector-set! v (+ 25 i) (bitwise-and (car xs) #xFFFFFFFF))
        (lp (cdr xs) (+ i 1))))
    (let lp ((xs f-params) (i 0))
      (when (and (pair? xs) (< i 4))
        (u32vector-set! v (+ 33 i) (f32->u32-bits (car xs)))
        (lp (cdr xs) (+ i 1))))
    (do ((i 0 (+ i 1))) ((= i 3))
      (let ((bid (u32vector-ref v (+ 1 i))))
        (when (< bid nb)
          (u32vector-set! v (+ 37 i) (bitwise-and (vector-ref strides bid) #xFFFFFFFF)))))
    (set! (gpu-program-ops-rev prog) (cons v (gpu-program-ops-rev prog)))
    (set! (gpu-program-ops-dirty? prog) #t)
    0))

(def (gpu-prog-set-output! prog logits-buf out-tok-buf out-val-buf vocab-size)
  (set! (gpu-program-out-logits-buf prog) logits-buf)
  (set! (gpu-program-out-tok-buf prog) out-tok-buf)
  (set! (gpu-program-out-val-buf prog) out-val-buf)
  (set! (gpu-program-vocab-size prog) vocab-size))

(def (gpu-prog-op-count prog) (vector-length (%ensure-ops-vec! prog)))
(def (gpu-prog-op-kind prog idx)
  (let ((ops (%ensure-ops-vec! prog)))
    (if (and (>= idx 0) (< idx (vector-length ops)))
      (u32vector-ref (vector-ref ops idx) 0)
      #xFFFFFFFF)))

(def (gpu-prog-read-op prog idx out-u32-40)
  (let ((ops (%ensure-ops-vec! prog)))
    (if (and (>= idx 0) (< idx (vector-length ops)))
      (let ((src (vector-ref ops idx)))
        (do ((i 0 (+ i 1))) ((= i 40)) (u32vector-set! out-u32-40 i (u32vector-ref src i)))
        0)
      -1)))

(def (gpu-prog-copy-buf! src-p src-b src-off dst-p dst-b dst-off nb)
  (blind-gpu-dev-copy-buf! (gpu-program-dev src-p) src-b src-off
                           (gpu-program-dev dst-p) dst-b dst-off nb))

;; Non-blocking same-device async BLIT_COPY via 1-record POD tape -> returns ticket id.
(def (gpu-prog-copy-buf-async! prog src-b src-off dst-b dst-off nb)
  (let ((tape (make-u8vector +dev-disp-bytes+ 0)))
    (%write-blit-copy! tape 0 src-b dst-b nb src-off dst-off)
    (gpu-prog-submit-tape! prog tape 1)))

(def (gpu-prog-write-u8! prog bid off u8 nb) (blind-gpu-dev-write-buf! (gpu-program-dev prog) bid off u8 nb))
(def (gpu-prog-write-u32! prog bid off u32 cnt) (blind-gpu-dev-write-buf! (gpu-program-dev prog) bid off u32 (* cnt 4)))
(def (gpu-prog-write-f32! prog bid off f32 cnt) (blind-gpu-dev-write-buf! (gpu-program-dev prog) bid off f32 (* cnt 4)))
(def (gpu-prog-read-u8! prog bid off u8 nb) (blind-gpu-dev-read-buf! (gpu-program-dev prog) bid off u8 nb))
(def (gpu-prog-read-u32! prog bid off u32 cnt) (blind-gpu-dev-read-buf! (gpu-program-dev prog) bid off u32 (* cnt 4)))
(def (gpu-prog-read-f32! prog bid off f32 cnt) (blind-gpu-dev-read-buf! (gpu-program-dev prog) bid off f32 (* cnt 4)))

(def (gpu-prog-submit-tape! prog tape-u8 nd (mark-recur-saved 0))
  (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape-u8 nd)))
    (when (and (>= tk 0) (not (= mark-recur-saved 0)))
      (set! (gpu-program-recur-inputs-saved? prog) #t))
    tk))

(def (gpu-prog-poll-ticket prog tk) (blind-gpu-dev-poll-ticket (gpu-program-dev prog) tk))
;; Non-blocking N:M Actor GPU wait: parks only the calling green thread on
;; `HostWakePipeCap.` (`device-wait-input!`) with 0 Gambit SMP carrier pinning,
;; then retires the completed ticket instantly via `blind-gpu-dev-wait-ticket!`.
(def (gpu-prog-wait-ticket! prog tk)
  (let ((dev (gpu-program-dev prog))
        (wp  (concurrent-table-ref +gpu-prog-wake-table+ prog #f)))
    (if (and wp (fixnum? tk) (fx>= tk 0))
      (let ((idev (vector-ref wp 0))
            (dbuf (vector-ref wp 1)))
        (let lp ()
          (let ((st (blind-gpu-dev-poll-ticket dev tk)))
            (if (not (fx= st 0))
              (blind-gpu-dev-wait-ticket! dev tk)
              (begin
                (host-wake-pipe-drain! idev dbuf)
                (if (not (fx= (blind-gpu-dev-poll-ticket dev tk) 0))
                  (blind-gpu-dev-wait-ticket! dev tk)
                  (begin
                    (host-wake-pipe-wait-input! idev 0.002)
                    (lp))))))))
      (blind-gpu-dev-wait-ticket! dev tk))))
(def (gpu-prog-release-tickets! prog) (blind-gpu-dev-release-tickets! (gpu-program-dev prog)))

;; -------------------------------------------------------------------------
;; 4. Pure-Scheme Shader Library & PSO Registry
;; -------------------------------------------------------------------------

(def (gpu-prog-load-library! prog lib-slot shader-src (fast-math 1))
  (let ((rc (blind-gpu-dev-load-library! (gpu-program-dev prog) lib-slot shader-src fast-math)))
    (when (= rc 0)
      (hash-clear! (gpu-program-pso-cache prog))
      (when (= lib-slot 1)
        (hash-clear! (gpu-program-amx-pso-cache prog))))
    rc))

(def (gpu-prog-compile-pso! prog shader-src fn-name)
  (let* ((dev (gpu-program-dev prog))
         (rc  (blind-gpu-dev-load-library! dev 7 shader-src 0)))
    (if (< rc 0) rc (blind-gpu-dev-resolve-pso! dev 7 fn-name 0 0 0 0))))

(def (gpu-prog-register-amx-pso! prog spec-kind tt shader-src fn-name)
  (let ((pid (gpu-prog-compile-pso! prog shader-src fn-name)))
    (if (< pid 0)
      pid
      (begin
        (hash-put! (gpu-program-amx-pso-cache prog) (cons spec-kind tt) pid)
        0))))

(def (gpu-prog-resolve-pso! prog lib-slot fn-name spec-kind has-tt tt has-b64 b64)
  (let ((amx-hit (and (>= spec-kind 0)
                      (hash-get (gpu-program-amx-pso-cache prog) (cons spec-kind tt)))))
    (if amx-hit
      amx-hit
      (let* ((key (list lib-slot fn-name has-tt tt has-b64 b64))
             (hit (hash-get (gpu-program-pso-cache prog) key)))
        (if hit
          hit
          (let ((pid (blind-gpu-dev-resolve-pso!
                       (gpu-program-dev prog) lib-slot fn-name has-tt tt has-b64 b64)))
            (when (>= pid 0)
              (hash-put! (gpu-program-pso-cache prog) key pid)
              (when (>= spec-kind 0)
                (hash-put! (gpu-program-amx-pso-cache prog) (cons spec-kind tt) pid)))
            pid))))))

;; -------------------------------------------------------------------------
;; 5. Pure-Scheme Reset, Recurrent Scanning/Snapshot/Replay, KV Compaction & Waves
;; -------------------------------------------------------------------------

(def (gpu-prog-reset! prog)
  (set! (gpu-program-pos prog) 0)
  (set! (gpu-program-emuu-kv-valid-prefix-floor prog) 0)
  (gpu-prog-bump-emuu-kv-write-epoch! prog)
  (gpu-prog-bump-emuu-kv-compaction-epoch! prog)
  (gpu-prog-bump-emuu-kv-prefix-epoch! prog)
  (set! (gpu-program-stage-slot prog) 0)
  (let ((lkv (gpu-program-layer-emuu-kv-pos prog)))
    (do ((i 0 (+ i 1))) ((= i (u32vector-length lkv))) (u32vector-set! lkv i 0)))
  (set! (gpu-program-oopp-compacted? prog) #f)
  (set! (gpu-program-last-plan-linear? prog) #f)
  (set! (gpu-program-recur-inputs-saved? prog) #f)
  (let* ((cache (gpu-program-recur-tape-cache prog))
         (y-scr (hash-get cache 'recur-y-scratch)))
    (when (and (vector? y-scr) (>= (vector-length y-scr) 4) (>= (vector-ref y-scr 3) 0))
      (gpu-prog-free-buf! prog (vector-ref y-scr 3)))
    (hash-clear! cache))
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (let ((eos (ple-host-state-eos-id ple)))
        (set! (ple-host-state-x-tm1 ple) eos)
        (set! (ple-host-state-x-tm2 ple) eos))))
  (let* ((nb    (gpu-program-n-bufs prog))
         (kinds (gpu-program-buf-kinds prog))
         (zids  (let lp ((i 0) (acc '()))
                  (if (>= i nb) (reverse acc)
                    (let ((k (vector-ref kinds i)))
                      (if (or (= k 1) (= k 2))
                        (lp (+ i 1) (cons i acc))
                        (lp (+ i 1) acc)))))))
    (when (pair? zids)
      (let* ((nd   (length zids))
             (tape (make-u8vector (* nd +dev-disp-bytes+) 0)))
        (let lp ((xs zids) (i 0))
          (when (pair? xs)
            (%write-blit-zero! tape i (car xs))
            (lp (cdr xs) (+ i 1))))
        (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd)))
          (when (>= tk 0) (gpu-prog-wait-ticket! prog tk)))))))

(def (%ensure-recur-scanned! prog)
  (unless (gpu-program-recur-scanned? prog)
    (set! (gpu-program-recur-scanned? prog) #t)
    (let* ((ops   (%ensure-ops-vec! prog))
           (nops  (vector-length ops))
           (seen  (make-hash-table))
           (bstrides (gpu-program-buf-strides prog))
           (bbytes   (gpu-program-buf-bytes prog))
           (bkinds   (gpu-program-buf-kinds prog))
           (nb       (gpu-program-n-bufs prog))
           (recur-bytes
             (lambda (bid)
               (let ((sb (vector-ref bstrides bid))
                     (bb (vector-ref bbytes bid)))
                 (if (> sb 0) (min bb (* sb +default-lean-batch-cap+)) bb))))
           (entries '())
           (gdn-qkv '())
           (gdn-ba  '()))
      (do ((i 0 (+ i 1))) ((= i nops))
        (let* ((op (vector-ref ops i))
               (k  (u32vector-ref op 0))
               (bid (cond ((= k +mg-op-gdn-recurrence+) (u32vector-ref op 3))
                          ((= k +mg-op-gdn-conv-silu+)  (u32vector-ref op 2))
                          ((= k +mg-op-ple-gate-conv+)  (u32vector-ref op 4))
                          (else +mg-none-buf+))))
          (when (and (< bid nb) (not (hash-get seen bid)))
            (hash-put! seen bid #t)
            (let* ((sz   (vector-ref bbytes bid))
                   (st   (if (= (vector-ref bkinds bid) 2) 1 0))
                   (snap (gpu-prog-alloc-raw-buf! prog sz st)))
              (set! entries (cons (vector bid snap (= k +mg-op-gdn-recurrence+)) entries))))
          (cond
            ((= k +mg-op-router-topk+)
             (set! (gpu-program-has-moe? prog) #t))
            ((= k +mg-op-gdn-recurrence+)
             (let* ((b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2))
                    (qkv-b (gpu-prog-alloc-raw-buf! prog (recur-bytes b0) 1))
                    (ba-b  (gpu-prog-alloc-raw-buf! prog (recur-bytes b1) 1)))
               (set! gdn-qkv (cons qkv-b gdn-qkv))
               (set! gdn-ba  (cons ba-b  gdn-ba))))
            ((and (= k +mg-op-ple-gate-conv+) (< (gpu-program-recur-ple-h4 prog) 0))
             (set! (gpu-program-recur-ple-h4 prog)
               (gpu-prog-alloc-raw-buf! prog (recur-bytes (u32vector-ref op 1)) 1))
             (set! (gpu-program-recur-ple-k prog)
               (gpu-prog-alloc-raw-buf! prog (recur-bytes (u32vector-ref op 2)) 1))
             (set! (gpu-program-recur-ple-v prog)
               (gpu-prog-alloc-raw-buf! prog (recur-bytes (u32vector-ref op 3)) 1))))))
      (set! (gpu-program-recur-entries prog) (reverse entries))
      (set! (gpu-program-recur-gdn-qkv prog) (list->vector (reverse gdn-qkv)))
      (set! (gpu-program-recur-gdn-ba prog)  (list->vector (reverse gdn-ba))))))

(def (gpu-prog-emuu-kv-write-epoch prog) => :fixnum (:- (gpu-program-emuu-kv-write-epoch prog) :fixnum))
;; Fail-closed default write-epoch bump: invalidates BOTH write & prefix epochs!
(def (gpu-prog-bump-emuu-kv-write-epoch! prog) => :fixnum
  (let ((nxt (fx+ (:- (gpu-program-emuu-kv-write-epoch prog) :fixnum) 1)))
    (set! (gpu-program-emuu-kv-write-epoch prog) nxt) (gpu-prog-bump-emuu-kv-prefix-epoch! prog) nxt))
;; Monotonic tail-append bump (`[pos0 .. pos0+n)`): preserves `emuu-kv-prefix-epoch` for O(1) envelope reuse!
(def (gpu-prog-bump-emuu-kv-tail-epoch! prog) => :fixnum
  (let ((nxt (fx+ (:- (gpu-program-emuu-kv-write-epoch prog) :fixnum) 1)))
    (set! (gpu-program-emuu-kv-write-epoch prog) nxt) nxt))
(def (gpu-prog-emuu-kv-compaction-epoch prog) => :fixnum (:- (gpu-program-emuu-kv-compaction-epoch prog) :fixnum))
(def (gpu-prog-bump-emuu-kv-compaction-epoch! prog) => :fixnum
  (let ((nxt (fx+ (:- (gpu-program-emuu-kv-compaction-epoch prog) :fixnum) 1)))
    (set! (gpu-program-emuu-kv-compaction-epoch prog) nxt) nxt))
(def (gpu-prog-emuu-kv-prefix-epoch prog) => :fixnum (:- (gpu-program-emuu-kv-prefix-epoch prog) :fixnum))
(def (gpu-prog-bump-emuu-kv-prefix-epoch! prog) => :fixnum
  (let ((nxt (fx+ (:- (gpu-program-emuu-kv-prefix-epoch prog) :fixnum) 1)))
    (set! (gpu-program-emuu-kv-prefix-epoch prog) nxt) nxt))
(def (gpu-prog-emuu-kv-valid-prefix-floor prog) => :fixnum (:- (gpu-program-emuu-kv-valid-prefix-floor prog) :fixnum))
(def (gpu-prog-set-emuu-kv-valid-prefix-floor! prog v) => :fixnum
  (let ((nv (fxmax 0 (:- v :fixnum)))) (set! (gpu-program-emuu-kv-valid-prefix-floor prog) nv) nv))
(def (gpu-prog-invalidate-emuu-kv-from! prog dst-pos) => :fixnum
  (let ((dp (:- dst-pos :fixnum)))
    (if (or (fx<= dp 0) (gpu-program-oopp-compacted? prog))
      (begin (set! (gpu-program-emuu-kv-valid-prefix-floor prog) 0)
             (gpu-prog-bump-emuu-kv-write-epoch! prog) (gpu-prog-bump-emuu-kv-compaction-epoch! prog) 0)
      (let ((nf (fxmin (:- (gpu-program-emuu-kv-valid-prefix-floor prog) :fixnum) dp)))
        (set! (gpu-program-emuu-kv-valid-prefix-floor prog) nf)
        (gpu-prog-bump-emuu-kv-tail-epoch! prog) (gpu-prog-bump-emuu-kv-compaction-epoch! prog) nf))))

(def (gpu-prog-pos prog) (gpu-program-pos prog))
(def (gpu-prog-set-pos! prog np)
  (when (and (>= np 0) (< np (gpu-program-max-seq prog)))
    (let* ((old (gpu-program-pos prog)) (lkv (gpu-program-layer-emuu-kv-pos prog)) (len (u32vector-length lkv)))
      (set! (gpu-program-pos prog) np)
      (cond
        ((or (= np 0) (gpu-program-oopp-compacted? prog))
         (gpu-prog-invalidate-emuu-kv-from! prog 0))
        ((< np old)
         (gpu-prog-invalidate-emuu-kv-from! prog np))
        (else (gpu-prog-bump-emuu-kv-tail-epoch! prog)))
      (cond
        ((= np 0)
         (do ((i 0 (+ i 1))) ((= i len)) (u32vector-set! lkv i 0))
         (set! (gpu-program-oopp-compacted? prog) #f)
  (set! (gpu-program-last-plan-linear? prog) #f))
        ((not (gpu-program-oopp-compacted? prog))
         (do ((i 0 (+ i 1))) ((= i len)) (u32vector-set! lkv i np)))
        (else
         (let ((delta (- np old)))
           (do ((i 0 (+ i 1))) ((= i len))
             (u32vector-set! lkv i (max 0 (+ (u32vector-ref lkv i) delta))))))))))
(def (%active-toks-buf prog)
  (if (= (gpu-program-stage-slot prog) 1) (gpu-program-toks-buf-alt prog) (gpu-program-toks-buf prog)))
(def (%active-plan-buf prog)
  (if (= (gpu-program-stage-slot prog) 1) (gpu-program-plan-buf-alt prog) (gpu-program-plan-buf prog)))
(def (%active-oopp-buf prog)
  (if (= (gpu-program-stage-slot prog) 1) (gpu-program-oopp-state-buf-alt prog) (gpu-program-oopp-state-buf prog)))
(def (gpu-prog-set-stage-slot! prog slot)
  (set! (gpu-program-stage-slot prog) (bitwise-and slot 1))
  (set! (gpu-program-last-plan-linear? prog) #f))
(def (gpu-prog-oopp-state-buf prog) (%active-oopp-buf prog))
(def (gpu-prog-layer-emuu-kv-pos prog) (gpu-program-layer-emuu-kv-pos prog))
(def (gpu-prog-oopp-compacted? prog) (gpu-program-oopp-compacted? prog))
(def (gpu-prog-set-oopp-compacted! prog flag) (set! (gpu-program-oopp-compacted? prog) (and flag #t)))
(def (gpu-prog-oopp-layer-meta prog) (gpu-program-oopp-layer-meta prog))
(def (gpu-prog-oopp-attn-lidx prog) (gpu-program-oopp-attn-lidx prog))
(def (gpu-prog-set-oopp-layer-meta! prog meta (attn-lidx '#()))
  (set! (gpu-program-oopp-layer-meta prog) meta)
  (set! (gpu-program-oopp-attn-lidx prog) attn-lidx))
(def (gpu-prog-advance-oopp-pos! prog cb layer-tokens-vec)
  (set! (gpu-program-pos prog) (+ (gpu-program-pos prog) cb))
  (let* ((lkv (gpu-program-layer-emuu-kv-pos prog))
         (nl  (min (u32vector-length lkv) (vector-length layer-tokens-vec)))
         (comp? (gpu-program-oopp-compacted? prog)))
    (do ((l 0 (+ l 1))) ((= l nl))
      (let ((bl (vector-ref layer-tokens-vec l)))
        (u32vector-set! lkv l (+ (u32vector-ref lkv l) bl))
        (when (< bl cb) (set! comp? #t))))
    (if comp?
      (begin
        (set! (gpu-program-oopp-compacted? prog) #t)
        (gpu-prog-invalidate-emuu-kv-from! prog 0))
      (gpu-prog-bump-emuu-kv-tail-epoch! prog))))
(def (gpu-prog-snapshot-oopp-cursors prog)
  (let* ((src (gpu-program-layer-emuu-kv-pos prog)) (len (u32vector-length src)) (cp (make-u32vector len 0)))
    (do ((i 0 (+ i 1))) ((= i len)) (u32vector-set! cp i (u32vector-ref src i)))
    (values (gpu-program-pos prog) cp (gpu-program-oopp-compacted? prog))))
(def (gpu-prog-restore-oopp-cursors! prog np lkv-snap compacted?)
  (when (and (>= np 0) (< np (gpu-program-max-seq prog)))
    (set! (gpu-program-pos prog) np)
    (gpu-prog-invalidate-emuu-kv-from! prog 0)
    (let ((dst (gpu-program-layer-emuu-kv-pos prog)))
      (if (u32vector? lkv-snap)
        (let ((n (min (u32vector-length dst) (u32vector-length lkv-snap))))
          (do ((i 0 (+ i 1))) ((= i n)) (u32vector-set! dst i (u32vector-ref lkv-snap i))))
        (do ((i 0 (+ i 1))) ((= i (u32vector-length dst))) (u32vector-set! dst i np)))
      (set! (gpu-program-oopp-compacted? prog) (and compacted? #t)))))
(def (gpu-prog-max-seq prog) (gpu-program-max-seq prog))
(def (gpu-prog-vocab-size prog) (gpu-program-vocab-size prog))

(def (gpu-prog-has-recurrent? prog)
  (%ensure-recur-scanned! prog)
  (pair? (gpu-program-recur-entries prog)))

(def (gpu-prog-has-ple? prog)
  (and (gpu-program-ple prog) #t))

(def (gpu-prog-wave-state! prog out-u32-4)
  (let ((ro-m (gpu-program-wave-gdn-readonly? prog)))
    (u32vector-set! out-u32-4 0 (if (gpu-program-wave-save-recur-in? prog) 1 0))
    (u32vector-set! out-u32-4 1 (cond ((integer? ro-m) ro-m) (ro-m 1) (else 0)))
    (u32vector-set! out-u32-4 2 (vector-length (gpu-program-recur-gdn-qkv prog)))
    (u32vector-set! out-u32-4 3 (if (>= (gpu-program-recur-ple-h4 prog) 0) 1 0))
    0))

;; Returns Scheme-owned runtime buffer table for `graph-dispatch-encoder.ss`.
(def (gpu-prog-runtime-bufs prog)
  (%ensure-recur-scanned! prog)
  (vector
    (%active-toks-buf prog)
    (%active-plan-buf prog)
    (gpu-program-moe-buckets-buf prog)
    (gpu-program-moe-tmp-buf prog)
    (gpu-program-recur-gdn-qkv prog)
    (gpu-program-recur-gdn-ba prog)
    (vector (gpu-program-recur-ple-h4 prog)
            (gpu-program-recur-ple-k prog)
            (gpu-program-recur-ple-v prog))
    (gpu-program-recur-entries prog)
    (%active-oopp-buf prog)))

(def (gpu-prog-buf-byte-size prog h)
  (if (and (>= h 0) (< h (gpu-program-n-bufs prog))) (vector-ref (gpu-program-buf-bytes prog) h) 0))

(def (gpu-prog-blit-pairs! prog pairs)
  (if (null? pairs) 0
    (let* ((nd (length pairs)) (tape (make-u8vector (* nd +dev-disp-bytes+) 0)))
      (let lp ((xs pairs) (i 0))
        (when (pair? xs) (%write-blit-copy! tape i (caar xs) (cdar xs)) (lp (cdr xs) (+ i 1))))
      (let ((tk (blind-gpu-dev-submit-tape! (gpu-program-dev prog) tape nd)))
        (if (< tk 0) -2 (begin (gpu-prog-wait-ticket! prog tk) 0))))))

;; Dock Tier-1 `:clan/poo/mop` staging & decision-head capabilities downward into `Std.Contracts`.
(register-gpu-prog-staging-capability!
  (make-gpu-prog-staging-capability 'runtime-device-program-staging gpu-prog-load-library! gpu-prog-register-amx-pso!))
(register-decision-head-device-program-capability!
  (make-decision-head-device-program-capability
    'runtime-blind-device-program gpu-program? gpu-prog-compile-pso! gpu-prog-alloc-raw-buf!
    gpu-prog-write-f32! gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-read-f32!))
