;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Zero-Graph GPU Program & Execution State
;;; (`runtime/decode/device-program.ss`).
;;;
;;; Formal Feature Name:        'blind-device-tape-actuator
;;; Formal Implementation Name: 'zero-graph-pure-scheme-ir-and-blind-tape-ffi
;;;
;;; Replaces ALL deleted C/ObjC computation-graph machinery (`metal_graph_exec.m`,
;;; `metal_graph_actuator.m` graph/wave/recurrent state, `kont_mg_op_kind_t`,
;;; `kont_mg_ple_host_t`):
;;;   - Owns all buffers, weight dtypes, op IR vectors, KV/recurrent snapshot
;;;     maps, dynamic PSO caches, PLE N-gram host lookup, and wave cursors in
;;;     pure Gerbil Scheme.
;;;   - Talks to hardware ONLY through the minimal zero-graph primitives in
;;;     `csrc/ffi-gpu-device.ss` (`alloc/read/write/copy`, `load_library`,
;;;     `compile_pso`, `resolve_pso`, `submit_tape`, `poll/wait_ticket`).

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! pack-gpu-dispatch-256b!
                 pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!)
        :tao3k/kontinuum/csrc/ffi-gpu-device
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 register-gpu-prog-staging-hooks!)
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/platforms
                 active-execution-platform)
        "gguf-mmap-store.ss"
        "ple-host-gather.ss"
        "unified-wave-compiler.ss")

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
  +dev-disp-blit-copy+ +dev-disp-blit-zero+
  +dev-buf-device+ +dev-buf-weight+ +dev-buf-dummy+
  ;; Program lifecycle & builder API
  (struct-out gpu-program)
  gpu-prog-create
  gpu-prog-close!
  gpu-prog-reset!
  gpu-prog-alloc-buf!
  gpu-prog-alloc-raw-buf!
  gpu-prog-free-buf!
  gpu-prog-bind-weight!
  gpu-prog-bind-ple!
  gpu-prog-append-op!
  gpu-prog-set-output!
  gpu-prog-op-count
  gpu-prog-op-kind
  gpu-prog-read-op
  gpu-prog-copy-buf!
  gpu-prog-copy-buf-async!
  gpu-prog-batch-cap
  gpu-prog-ensure-batch-capacity!
  gpu-prog-trim-scratch!
  ;; Direct UMA read/write/tape primitives (used by runtime + Pillars 1-4!)
  gpu-prog-write-u8!
  gpu-prog-write-u32!
  gpu-prog-write-f32!
  gpu-prog-read-u32!
  gpu-prog-read-f32!
  gpu-prog-submit-tape!
  gpu-prog-poll-ticket
  gpu-prog-wait-ticket!
  gpu-prog-release-tickets!
  ;; Shader library & PSO registry (100% Scheme-owned)
  gpu-prog-load-library!
  gpu-prog-register-amx-pso!
  gpu-prog-compile-pso!
  gpu-prog-resolve-pso!
  ;; Pure-Scheme wave, KV-compaction & recurrent primitives
  gpu-prog-pos
  gpu-prog-set-pos!
  gpu-prog-max-seq
  gpu-prog-vocab-size
  gpu-prog-has-recurrent?
  gpu-prog-has-ple?
  gpu-prog-wave-state!
  gpu-prog-runtime-bufs
  gpu-prog-begin-wave!
  gpu-prog-end-wave!
  gpu-prog-compact-kv-plan!
  gpu-prog-recur-snapshot!
  gpu-prog-recur-restore!
  gpu-prog-recur-replay!
  gpu-prog-recur-restore-and-replay!
  gpu-prog-commit-wave-1cb!
  gpu-prog-buf-byte-size
  gpu-prog-blit-pairs!
  gpu-prog-shared-encoder-cell
  gpu-prog-shared-tape-encoder!
  gpu-prog-oopp-state-buf
  gpu-prog-layer-kv-pos
  gpu-prog-oopp-compacted?
  gpu-prog-set-oopp-compacted!
  gpu-prog-oopp-layer-meta
  gpu-prog-oopp-attn-lidx
  gpu-prog-set-oopp-layer-meta!
  gpu-prog-advance-oopp-pos!
  gpu-prog-snapshot-oopp-cursors
  gpu-prog-restore-oopp-cursors!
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
(def +dev-disp-blit-copy+ 3)
(def +dev-disp-blit-zero+ 4)
(def +dev-buf-device+     #x00000000)
(def +dev-buf-weight+     #x10000000)
(def +dev-buf-dummy+      #x0FFFFFFF)

(def +default-lean-batch-cap+ 64)
(def +batch-scratch-cap+      (* 512 1024))
(def +emmu-kv-plan-bytes+     1120)
(def +lean-moe-tmp-bytes+     (* 4 1024 1024))

(def (%platform-initial-batch-cap)
  (let* ((plat (active-execution-platform))
         (mb   (and plat (.@ plat max-batch)))
         (envb (string->number (getenv "KONT_CHUNK_PREFILL" "2048")))
         (base (if (and (fixnum? mb) (> mb 0)) mb +default-lean-batch-cap+)))
    (max base (if (and (fixnum? envb) (> envb 0)) (min 2048 envb) 2048))))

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

(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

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
   oopp-state-buf layer-kv-pos oopp-compacted? oopp-layer-meta oopp-attn-lidx tmp-oopp-pos-u32
   ;; N=2 async double-buffered staging banks (`slot 0` primary / `slot 1` alt) + max H cache
   toks-buf-alt plan-buf-alt oopp-state-buf-alt stage-slot max-moe-h has-moe? last-plan-linear?)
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
  (let ((dev (c-kont-gpu-dev-create)))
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
                -1 -1 -1 0 0 #f #f))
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
      p)))

(def (gpu-prog-shared-encoder-cell prog) (gpu-program-shared-enc-cell prog))
(def (gpu-prog-shared-tape-encoder! prog create-fn)
  (shared-encoder-cell-get-or-bind! (gpu-program-shared-enc-cell prog) create-fn))

(def (gpu-prog-close! prog)
  (when (and prog (gpu-program-dev prog))
    (shared-encoder-cell-close! (gpu-program-shared-enc-cell prog))
    (hash-clear! (gpu-program-recur-tape-cache prog))
    (c-kont-gpu-dev-close (gpu-program-dev prog))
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
(def (gpu-prog-alloc-raw-buf! prog n-bytes (storage-kind 0))
  (let ((id (c-kont-gpu-dev-alloc-buf (gpu-program-dev prog) n-bytes storage-kind)))
    (when (< id 0) (error "gpu-prog-alloc-raw-buf! failed" n-bytes storage-kind))
    (%record-buf-meta! prog id n-bytes n-bytes (if (= storage-kind 1) 2 0))
    id))

;; Epoch-quiesced physical buffer reclaim via zero-new-FFI `n_bytes == 0` sentinel.
(def (gpu-prog-free-buf! prog buf-id)
  (if (or (not prog) (not (gpu-program-dev prog)) (< buf-id 0))
    -1
    (let ((rc (c-kont-gpu-dev-alloc-buf (gpu-program-dev prog) 0 buf-id)))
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

;; Model-level buffer allocation (`kind`: 0=scratch [x batch-cap multiplier if <=512KiB],
;; 1=shared persistent state [zeroed on reset], 2=private KV/state [zeroed on reset]).
(def (gpu-prog-alloc-buf! prog stride-bytes kind)
  (let* ((bcap        (gpu-program-batch-cap prog))
         (alloc-bytes (if (and (= kind 0) (<= stride-bytes +batch-scratch-cap+))
                        (* stride-bytes bcap)
                        stride-bytes))
         (storage     (if (= kind 2) 1 0))
         (id          (c-kont-gpu-dev-alloc-buf (gpu-program-dev prog) alloc-bytes storage)))
    (when (< id 0) (error "gpu-prog-alloc-buf! failed" stride-bytes kind))
    (%record-buf-meta! prog id stride-bytes alloc-bytes kind)
    id))

(def (gpu-prog-bind-weight! prog tensor-name)
  (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
    (if (or (not path) (= nb 0))
      -1
      (let ((wid (c-kont-gpu-dev-bind-file-range (gpu-program-dev prog) path off nb)))
        (when (>= wid 0)
          (let ((wd (%ensure-vec-cap! (gpu-program-weight-dtypes prog) wid 0)))
            (set! (gpu-program-weight-dtypes prog) wd)
            (vector-set! wd wid gt))
          (when (>= wid (gpu-program-n-weights prog))
            (set! (gpu-program-n-weights prog) (+ wid 1))))
        wid))))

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
  (c-kont-gpu-dev-copy-buf (gpu-program-dev src-p) src-b src-off
                           (gpu-program-dev dst-p) dst-b dst-off nb))

;; Non-blocking same-device async BLIT_COPY via 1-record POD tape -> returns ticket id.
(def (gpu-prog-copy-buf-async! prog src-b src-off dst-b dst-off nb)
  (let ((tape (make-u8vector +dev-disp-bytes+ 0)))
    (%write-blit-copy! tape 0 src-b dst-b nb src-off dst-off)
    (gpu-prog-submit-tape! prog tape 1)))

(def (gpu-prog-write-u8! prog bid off u8 nb)
  (c-kont-gpu-dev-write-buf (gpu-program-dev prog) bid off u8 nb))
(def (gpu-prog-write-u32! prog bid off u32 cnt)
  (c-kont-gpu-dev-write-buf (gpu-program-dev prog) bid off u32 (* cnt 4)))
(def (gpu-prog-write-f32! prog bid off f32 cnt)
  (c-kont-gpu-dev-write-buf (gpu-program-dev prog) bid off f32 (* cnt 4)))
(def (gpu-prog-read-u32! prog bid off u32 cnt)
  (c-kont-gpu-dev-read-buf (gpu-program-dev prog) bid off u32 (* cnt 4)))
(def (gpu-prog-read-f32! prog bid off f32 cnt)
  (c-kont-gpu-dev-read-buf (gpu-program-dev prog) bid off f32 (* cnt 4)))

(def (gpu-prog-submit-tape! prog tape-u8 nd (mark-recur-saved 0))
  (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape-u8 nd)))
    (when (and (>= tk 0) (not (= mark-recur-saved 0)))
      (set! (gpu-program-recur-inputs-saved? prog) #t))
    tk))

(def (gpu-prog-poll-ticket prog tk) (c-kont-gpu-dev-poll-ticket (gpu-program-dev prog) tk))
(def (gpu-prog-wait-ticket! prog tk) (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk))
(def (gpu-prog-release-tickets! prog) (c-kont-gpu-dev-release-tickets (gpu-program-dev prog)))

;; -------------------------------------------------------------------------
;; 4. Pure-Scheme Shader Library & PSO Registry
;; -------------------------------------------------------------------------

(def (gpu-prog-load-library! prog lib-slot shader-src)
  (let ((rc (c-kont-gpu-dev-load-library (gpu-program-dev prog) lib-slot shader-src 1)))
    (when (= rc 0)
      (hash-clear! (gpu-program-pso-cache prog))
      (when (= lib-slot 1)
        (hash-clear! (gpu-program-amx-pso-cache prog))))
    rc))

(def (gpu-prog-compile-pso! prog shader-src fn-name)
  (let* ((dev (gpu-program-dev prog))
         (rc  (c-kont-gpu-dev-load-library dev 7 shader-src 0)))
    (if (< rc 0) rc (c-kont-gpu-dev-resolve-pso dev 7 fn-name 0 0 0 0))))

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
          (let ((pid (c-kont-gpu-dev-resolve-pso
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
  (set! (gpu-program-stage-slot prog) 0)
  (let ((lkv (gpu-program-layer-kv-pos prog)))
    (do ((i 0 (+ i 1))) ((= i (u32vector-length lkv))) (u32vector-set! lkv i 0)))
  (set! (gpu-program-oopp-compacted? prog) #f)
  (set! (gpu-program-last-plan-linear? prog) #f)
  (set! (gpu-program-recur-inputs-saved? prog) #f)
  (hash-clear! (gpu-program-recur-tape-cache prog))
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
        (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd)))
          (when (>= tk 0) (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk)))))))

(def (%ensure-recur-scanned! prog)
  (unless (gpu-program-recur-scanned? prog)
    (set! (gpu-program-recur-scanned? prog) #t)
    (let* ((ops   (%ensure-ops-vec! prog))
           (nops  (vector-length ops))
           (seen  (make-hash-table))
           (bbytes (gpu-program-buf-bytes prog))
           (bkinds (gpu-program-buf-kinds prog))
           (nb     (gpu-program-n-bufs prog))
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
                    (qkv-b (gpu-prog-alloc-raw-buf! prog (vector-ref bbytes b0) 1))
                    (ba-b  (gpu-prog-alloc-raw-buf! prog (vector-ref bbytes b1) 1)))
               (set! gdn-qkv (cons qkv-b gdn-qkv))
               (set! gdn-ba  (cons ba-b  gdn-ba))))
            ((and (= k +mg-op-ple-gate-conv+) (< (gpu-program-recur-ple-h4 prog) 0))
             (set! (gpu-program-recur-ple-h4 prog)
               (gpu-prog-alloc-raw-buf! prog (vector-ref bbytes (u32vector-ref op 1)) 1))
             (set! (gpu-program-recur-ple-k prog)
               (gpu-prog-alloc-raw-buf! prog (vector-ref bbytes (u32vector-ref op 2)) 1))
             (set! (gpu-program-recur-ple-v prog)
               (gpu-prog-alloc-raw-buf! prog (vector-ref bbytes (u32vector-ref op 3)) 1))))))
      (set! (gpu-program-recur-entries prog) (reverse entries))
      (set! (gpu-program-recur-gdn-qkv prog) (list->vector (reverse gdn-qkv)))
      (set! (gpu-program-recur-gdn-ba prog)  (list->vector (reverse gdn-ba))))))

(def (gpu-prog-pos prog) (gpu-program-pos prog))
(def (gpu-prog-set-pos! prog np)
  (when (and (>= np 0) (< np (gpu-program-max-seq prog)))
    (let* ((old (gpu-program-pos prog))
           (lkv (gpu-program-layer-kv-pos prog))
           (len (u32vector-length lkv)))
      (set! (gpu-program-pos prog) np)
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
(def (gpu-prog-layer-kv-pos prog) (gpu-program-layer-kv-pos prog))
(def (gpu-prog-oopp-compacted? prog) (gpu-program-oopp-compacted? prog))
(def (gpu-prog-set-oopp-compacted! prog flag) (set! (gpu-program-oopp-compacted? prog) (and flag #t)))
(def (gpu-prog-oopp-layer-meta prog) (gpu-program-oopp-layer-meta prog))
(def (gpu-prog-oopp-attn-lidx prog) (gpu-program-oopp-attn-lidx prog))
(def (gpu-prog-set-oopp-layer-meta! prog meta (attn-lidx '#()))
  (set! (gpu-program-oopp-layer-meta prog) meta)
  (set! (gpu-program-oopp-attn-lidx prog) attn-lidx))
(def (gpu-prog-advance-oopp-pos! prog cb layer-tokens-vec)
  (set! (gpu-program-pos prog) (+ (gpu-program-pos prog) cb))
  (let* ((lkv (gpu-program-layer-kv-pos prog))
         (nl  (min (u32vector-length lkv) (vector-length layer-tokens-vec)))
         (comp? (gpu-program-oopp-compacted? prog)))
    (do ((l 0 (+ l 1))) ((= l nl))
      (let ((bl (vector-ref layer-tokens-vec l)))
        (u32vector-set! lkv l (+ (u32vector-ref lkv l) bl))
        (when (< bl cb) (set! comp? #t))))
    (when comp? (set! (gpu-program-oopp-compacted? prog) #t))))
(def (gpu-prog-snapshot-oopp-cursors prog)
  (let* ((src (gpu-program-layer-kv-pos prog))
         (len (u32vector-length src))
         (cp  (make-u32vector len 0)))
    (do ((i 0 (+ i 1))) ((= i len)) (u32vector-set! cp i (u32vector-ref src i)))
    (values (gpu-program-pos prog) cp (gpu-program-oopp-compacted? prog))))
(def (gpu-prog-restore-oopp-cursors! prog np lkv-snap compacted?)
  (when (and (>= np 0) (< np (gpu-program-max-seq prog)))
    (set! (gpu-program-pos prog) np)
    (let ((dst (gpu-program-layer-kv-pos prog)))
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

(def (%prog-max-moe-h prog)
  (let ((cached (gpu-program-max-moe-h prog)))
    (if (> cached 0)
      cached
      (let* ((ops (%ensure-ops-vec! prog)) (n (vector-length ops)) (mh 0))
        (do ((i 0 (+ i 1))) ((= i n))
          (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
            (when (or (= k +mg-op-router-topk+) (= k +mg-op-moe-down-acc+))
              (set! mh (max mh (u32vector-ref op 25))))))
        (let ((res (if (> mh 0) mh 4096)))
          (set! (gpu-program-max-moe-h prog) res)
          res)))))

(def (gpu-prog-begin-wave! prog toks-s32 n save-rec plan-u8-opt)
  (cond
    ((<= n 0) -1)
    ((>= (+ (gpu-program-pos prog) n) (gpu-program-max-seq prog)) -2)
    ((and plan-u8-opt (< (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)) -2)
    (else
     (gpu-prog-ensure-batch-capacity! prog n)
     (%ensure-recur-scanned! prog)
     (set! (gpu-program-wave-t0-ms prog) (%now-ms))
     ;; Ensure moe-tmp private scratch capacity using exact model hidden size `H`
     (let* ((mh   (%prog-max-moe-h prog))
            (need (* n 8 mh 4)))
       (when (> need (gpu-program-moe-tmp-bytes prog))
         (let ((old (gpu-program-moe-tmp-buf prog))
               (nb  (gpu-prog-alloc-raw-buf! prog need 1)))
           (set! (gpu-program-moe-tmp-buf prog) nb)
           (set! (gpu-program-moe-tmp-bytes prog) need)
           (when (>= old 0) (gpu-prog-free-buf! prog old)))))
     ;; Stage EMMU-KV tree plan (or fast 12B linear wave header on consecutive linear steps)
     (let ((pbuf (%active-plan-buf prog)))
       (if plan-u8-opt
         (begin
           (set! (gpu-program-last-plan-linear? prog) #f)
           (gpu-prog-write-u8! prog pbuf 0 plan-u8-opt +emmu-kv-plan-bytes+))
         (let ((pu (gpu-program-tmp-plan-u8 prog)))
           (if (gpu-program-last-plan-linear? prog)
             (begin
               (%put-u32! pu 0 0)                     ;; is_tree = 0
               (%put-u32! pu 4 (gpu-program-pos prog)) ;; spine_pos0
               (%put-u32! pu 8 n)                     ;; n_nodes
               (gpu-prog-write-u8! prog pbuf 0 pu 12))
             (begin
               (u8vector-fill! pu 0)
               (%put-u32! pu 0 0)
               (%put-u32! pu 4 (gpu-program-pos prog))
               (%put-u32! pu 8 n)
               (gpu-prog-write-u8! prog pbuf 0 pu +emmu-kv-plan-bytes+)
               (set! (gpu-program-last-plan-linear? prog) #t))))))
     ;; Stage clamped token IDs into active slot
     (let ((tu    (gpu-program-tmp-toks-u32 prog))
           (wtoks (gpu-program-recur-wave-toks prog))
           (V     (gpu-program-vocab-size prog)))
       (do ((b 0 (+ b 1))) ((= b n))
         (let ((tk (s32vector-ref toks-s32 b)))
           (u32vector-set! tu b (if (and (>= tk 0) (or (= V 0) (< tk V))) tk 0))
           (s32vector-set! wtoks b tk)))
       (gpu-prog-write-u32! prog (%active-toks-buf prog) 0 tu n))
     ;; Stage logical RoPE positions into `MgOoppState.orig_pos` (offset 16384) when KV is compacted
     (when (gpu-program-oopp-compacted? prog)
       (let* ((op   (gpu-program-tmp-oopp-pos-u32 prog))
              (p0   (gpu-program-pos prog))
              (get32 (lambda (u off)
                       (bitwise-ior
                         (u8vector-ref u off)
                         (arithmetic-shift (u8vector-ref u (+ off 1)) 8)
                         (arithmetic-shift (u8vector-ref u (+ off 2)) 16)
                         (arithmetic-shift (u8vector-ref u (+ off 3)) 24))))
              (mode (if plan-u8-opt (get32 plan-u8-opt 1024) 0))
              (bp   (if (and plan-u8-opt (= mode 2)) (get32 plan-u8-opt 1032) p0)))
         (do ((b 0 (+ b 1))) ((= b n))
           (u32vector-set! op b
             (if (and plan-u8-opt (not (= mode 0)))
               (+ bp (get32 plan-u8-opt (+ 512 (* b 4))))
               (+ p0 b))))
         (gpu-prog-write-u32! prog (%active-oopp-buf prog) 16384 op n)))
     ;; Recurrent wave flags (`0=write`, `1=ro-linear`, `2=ro-tree` zero-blit!)
     (let* ((has-r?   (pair? (gpu-program-recur-entries prog)))
            (is-tree? (and plan-u8-opt (= (u8vector-ref plan-u8-opt 1024) 1)))
            (save?    (and (not (= save-rec 0)) has-r? (> n 1)))
            (ro-mode  (if (and has-r? (>= n 1) (<= n 8)
                               (or is-tree? (and (> n 1) (= save-rec 2))))
                        (if is-tree? 2 1)
                        0))
            (ro?      (> ro-mode 0)))
       (set! (gpu-program-recur-wave-B prog) n)
       (set! (gpu-program-wave-save-recur-in? prog) save?)
       (set! (gpu-program-wave-gdn-readonly? prog) ro-mode)
       (when save? (set! (gpu-program-recur-inputs-saved? prog) #f))
       (when (or save? ro?)
         (let ((ple (gpu-program-ple prog)))
           (when ple
             (set! (ple-host-state-saved-x-tm1 ple) (ple-host-state-x-tm1 ple))
             (set! (ple-host-state-saved-x-tm2 ple) (ple-host-state-x-tm2 ple))))
         (set! (gpu-program-recur-snap-pos0 prog) (gpu-program-pos prog))))
     ;; Pure-Scheme PLE host gather for Qwen4-35B (0-ULP bit-exact!)
     (let ((ple (gpu-program-ple prog)))
       (when ple
         (let* ((tbuf  (ple-host-state-target-buf-id ple))
                (stride-f (quotient (vector-ref (gpu-program-buf-strides prog) tbuf) 4))
                (out-f (ple-host-state-out-f32 ple))
                (orig1 (ple-host-state-x-tm1 ple))
                (orig2 (ple-host-state-x-tm2 ple)))
           (do ((b 0 (+ b 1))) ((= b n))
             (let ((tk (s32vector-ref toks-s32 b)))
               (ple-gather-slot! (gpu-program-store prog) ple tk out-f (* b stride-f))
               (set! (ple-host-state-x-tm2 ple) (ple-host-state-x-tm1 ple))
               (set! (ple-host-state-x-tm1 ple) tk)))
           (set! (ple-host-state-wave-x-tm1 ple) (ple-host-state-x-tm1 ple))
           (set! (ple-host-state-wave-x-tm2 ple) (ple-host-state-x-tm2 ple))
           (set! (ple-host-state-x-tm1 ple) orig1)
           (set! (ple-host-state-x-tm2 ple) orig2)
           (gpu-prog-write-f32! prog tbuf 0 out-f (* n stride-f)))))
     0)))

(def (gpu-prog-end-wave! prog n run-lmhead advance-pos out-next-s32 meta4-u32)
  (if (<= n 0)
    -1
    (let* ((dt-ms (- (%now-ms) (gpu-program-wave-t0-ms prog)))
           (nan-f 0))
      (when (not (= advance-pos 0))
        (let ((ple (gpu-program-ple prog)))
          (when ple
            (set! (ple-host-state-x-tm1 ple) (ple-host-state-wave-x-tm1 ple))
            (set! (ple-host-state-x-tm2 ple) (ple-host-state-wave-x-tm2 ple))))
        (set! (gpu-program-pos prog) (+ (gpu-program-pos prog) n))
        (let ((lkv (gpu-program-layer-kv-pos prog)))
          (do ((l 0 (+ l 1))) ((= l (u32vector-length lkv)))
            (u32vector-set! lkv l (+ (u32vector-ref lkv l) n)))))
      (when (and (not (= run-lmhead 0))
                 (>= (gpu-program-out-tok-buf prog) 0)
                 (>= (gpu-program-out-val-buf prog) 0))
        (let ((ot (gpu-program-tmp-out-u32 prog))
              (ov (gpu-program-tmp-out-f32 prog)))
          (gpu-prog-read-u32! prog (gpu-program-out-tok-buf prog) 0 ot n)
          (gpu-prog-read-f32! prog (gpu-program-out-val-buf prog) 0 ov n)
          (do ((b 0 (+ b 1))) ((= b n))
            (unless (flfinite? (f32vector-ref ov b)) (set! nan-f 1))
            (when out-next-s32
              (s32vector-set! out-next-s32 b (u32vector-ref ot b))))))
      (when meta4-u32
        (let ((moe-e 0))
          (when (gpu-program-has-moe? prog)
            (let ((bkt (gpu-program-tmp-bkt-u32 prog)))
              (gpu-prog-read-u32! prog (gpu-program-moe-buckets-buf prog) 0 bkt 17)
              (set! moe-e (* (u32vector-ref bkt 16) 100))))
          (u32vector-set! meta4-u32 0 nan-f)
          (u32vector-set! meta4-u32 1 (max 1 (inexact->exact (round (* (max 0.001 dt-ms) 1000.0)))))
          (u32vector-set! meta4-u32 2 (gpu-program-pos prog))
          (u32vector-set! meta4-u32 3 moe-e)))
      0)))

(def (gpu-prog-compact-kv-plan! prog plan-u8 (lo-op 0) (hi-op -1))
  (if (or (not plan-u8) (< (u8vector-length plan-u8) +emmu-kv-plan-bytes+))
    -1
    (let ((pid (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0)))
      (if (< pid 0)
        -6
        (let* ((ops  (%ensure-ops-vec! prog))
               (nops (vector-length ops))
               (lo   (max 0 lo-op))
               (hi   (if (< hi-op 0) nops (min nops hi-op)))
               (plan-b (%active-plan-buf prog))
               (qkv-ops (let lp ((i lo) (acc '()))
                          (if (>= i hi) (reverse acc)
                            (let ((op (vector-ref ops i)))
                              (if (= (u32vector-ref op 0) +mg-op-qkv-prep+)
                                (lp (+ i 1) (cons op acc))
                                (lp (+ i 1) acc)))))))
          (gpu-prog-write-u8! prog plan-b 0 plan-u8 +emmu-kv-plan-bytes+)
          (if (null? qkv-ops)
            0
            (let* ((nd   (length qkv-ops))
                   (tape (make-u8vector (* nd +dev-disp-bytes+) 0)))
              (let ((comp? (gpu-program-oopp-compacted? prog))
                    (lkv   (gpu-program-layer-kv-pos prog))
                    (alidx (gpu-program-oopp-attn-lidx prog)))
                (let lp ((xs qkv-ops) (i 0))
                  (when (pair? xs)
                    (let* ((op     (car xs))
                           (kv-k   (u32vector-ref op 4))
                           (kv-v   (u32vector-ref op 5))
                           (stride (* (u32vector-ref op 26) (u32vector-ref op 27)))
                           (kv-cap (u32vector-ref op 29))
                           (pov    (if (and comp? (< i (vector-length alidx)))
                                     (u32vector-ref lkv (vector-ref alidx i))
                                     #xFFFFFFFF)))
                      (%write-compute-rec!
                        tape i +dev-disp-threads+ pid stride 1 1 256 1 1
                        `((0 ,kv-k) (1 ,kv-v) (2 ,plan-b))
                        `((3 ,stride) (4 ,kv-cap) (5 ,pov))))
                    (lp (cdr xs) (+ i 1)))))
              (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd)))
                (if (< tk 0) -5 (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk))))))))))

(def (%submit-recur-copy! prog to-snap? skip-gdn-s?)
  (let* ((cache (gpu-program-recur-tape-cache prog))
         (key   (list 'copy to-snap? skip-gdn-s?))
         (hit   (hash-get cache key)))
    (if hit
      (let ((nd (cdr hit)))
        (if (= nd 0) 0
          (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) (car hit) nd)))
            (if (< tk 0) -2 (begin (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk) 0)))))
      (let* ((entries (gpu-program-recur-entries prog))
             (pairs   (let lp ((xs entries) (acc '()))
                        (if (null? xs) (reverse acc)
                          (let ((e (car xs)))
                            (if (and skip-gdn-s? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc)))))))
             (nd      (length pairs))
             (tape    (if (= nd 0) #f (make-u8vector (* nd +dev-disp-bytes+) 0))))
        (when tape
          (let lp ((xs pairs) (i 0))
            (when (pair? xs)
              (let ((live (vector-ref (car xs) 0)) (snap (vector-ref (car xs) 1)))
                (%write-blit-copy! tape i (if to-snap? live snap) (if to-snap? snap live)))
              (lp (cdr xs) (+ i 1)))))
        (hash-put! cache key (cons tape nd))
        (if (= nd 0) 0
          (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd)))
            (if (< tk 0) -2 (begin (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk) 0))))))))

(def (gpu-prog-buf-byte-size prog h)
  (if (and (>= h 0) (< h (gpu-program-n-bufs prog))) (vector-ref (gpu-program-buf-bytes prog) h) 0))

(def (gpu-prog-blit-pairs! prog pairs)
  (if (null? pairs) 0
    (let* ((nd (length pairs)) (tape (make-u8vector (* nd +dev-disp-bytes+) 0)))
      (let lp ((xs pairs) (i 0))
        (when (pair? xs) (%write-blit-copy! tape i (caar xs) (cdar xs)) (lp (cdr xs) (+ i 1))))
      (let ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd)))
        (if (< tk 0) -2 (begin (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk) 0))))))

(def (%ple-restore-host! prog)
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (set! (ple-host-state-x-tm1 ple) (ple-host-state-saved-x-tm1 ple))
      (set! (ple-host-state-x-tm2 ple) (ple-host-state-saved-x-tm2 ple)))))

(def (gpu-prog-recur-snapshot! prog)
  (%ensure-recur-scanned! prog)
  (let ((ple (gpu-program-ple prog)))
    (when ple
      (set! (ple-host-state-saved-x-tm1 ple) (ple-host-state-x-tm1 ple))
      (set! (ple-host-state-saved-x-tm2 ple) (ple-host-state-x-tm2 ple))))
  (set! (gpu-program-recur-snap-pos0 prog) (gpu-program-pos prog))
  (set! (gpu-program-wave-gdn-readonly? prog) 0)
  (%submit-recur-copy! prog #t #f))

(def (gpu-prog-recur-restore! prog)
  (%ensure-recur-scanned! prog)
  (%ple-restore-host! prog)
  (let ((ro-m (gpu-program-wave-gdn-readonly? prog)))
    (%submit-recur-copy! prog #f (and ro-m (not (equal? ro-m 0))))))

(def (%run-recur-replay-core! prog n-acc include-restore? (plan-u8-opt #f) (needs-compact? #f))
  (%ensure-recur-scanned! prog)
  (when include-restore? (%ple-restore-host! prog))
  (cond
    ((or (<= n-acc 0) (null? (gpu-program-recur-entries prog))) 0)
    ((or (not (gpu-program-recur-inputs-saved? prog)) (> n-acc (gpu-program-recur-wave-B prog))) -4)
    (else
     (let* ((ro-m  (gpu-program-wave-gdn-readonly? prog))
            (ro?   (and ro-m (not (equal? ro-m 0))))
            (pos0  (gpu-program-recur-snap-pos0 prog))
            (plan-b (%active-plan-buf prog))
            (cmp?  (and needs-compact? plan-u8-opt (>= (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)))
            (cache (gpu-program-recur-tape-cache prog))
            (key   (list 'replay include-restore? ro? cmp? n-acc))
            (hit   (hash-get cache key))
            (entry
              (or hit
                  (let* ((ops     (%ensure-ops-vec! prog)) (nops (vector-length ops))
                         (gdn-qkv (gpu-program-recur-gdn-qkv prog)) (gdn-ba (gpu-program-recur-gdn-ba prog))
                         (n-gdn   (vector-length gdn-qkv))
                         (ple-h4  (gpu-program-recur-ple-h4 prog)) (ple-k (gpu-program-recur-ple-k prog))
                         (ple-v   (gpu-program-recur-ple-v prog))
                         (rpairs  (if include-restore?
                                    (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                                      (if (null? xs) (reverse acc)
                                        (let ((e (car xs)))
                                          (if (and ro? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc))))))
                                    '()))
                         (p-cmp   (if cmp? (gpu-prog-resolve-pso! prog 1 "mg_compact_rows_by_plan" -1 0 0 0 0) -1))
                         (p-ple   (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0))
                         (p-conv  (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                         (p-l2    (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                         (p-rec   (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0))
                         (tape    (make-u8vector (* (max 16 (+ (length rpairs) (* n-gdn 5) 4)) +dev-disp-bytes+) 0))
                         (nd 0) (gi 0) (pos-offs '())
                         (hw (lambda (w) (if (= w #xFFFFFFFF) +dev-buf-dummy+ (bitwise-ior +dev-buf-weight+ w)))))
                    (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 1) (vector-ref e 0)) (set! nd (+ nd 1))) rpairs)
                    (do ((i 0 (+ i 1))) ((= i nops))
                      (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
                        (cond
                          ((and (= k +mg-op-ple-gate-conv+) (>= ple-h4 0) (>= p-ple 0))
                           (%write-compute-rec! tape nd +dev-disp-tg+ p-ple (u32vector-ref op 26) 1 1 256 1 1
                             `((0 ,ple-h4) (1 ,ple-k) (2 ,ple-v) (3 ,(hw (u32vector-ref op 9))) (4 ,(hw (u32vector-ref op 10))) (5 ,(hw (u32vector-ref op 11))) (6 ,(hw (u32vector-ref op 12))) (7 ,(u32vector-ref op 4)))
                             `((8 ,(u32vector-ref op 25)) (9 ,pos0) (10 ,(u32vector-ref op 26)) (11 ,(u32vector-ref op 27)) (12 ,n-acc) (13 ,(u32vector-ref op 33))))
                           (set! pos-offs (cons (+ (* nd +dev-disp-bytes+) 180) pos-offs)) (set! nd (+ nd 1)))
                          ((and (= k +mg-op-gdn-conv-silu+) (< gi n-gdn) (>= p-conv 0))
                           (let ((nch (u32vector-ref op 25)) (sf (quotient (u32vector-ref op 37) 4)))
                             (when (and cmp? (>= p-cmp 0))
                               (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp sf 1 1 256 1 1 `((0 ,(vector-ref gdn-qkv gi)) (1 ,plan-b)) `((2 ,sf))) (set! nd (+ nd 1)))
                             (%write-compute-rec! tape nd +dev-disp-threads+ p-conv nch 1 1 256 1 1
                               `((0 ,(vector-ref gdn-qkv gi)) (1 ,(u32vector-ref op 2)) (2 ,(hw (u32vector-ref op 9))) (6 ,plan-b)) `((3 ,nch) (4 ,sf) (5 ,n-acc) (7 0)))
                             (set! nd (+ nd 1))))
                          ((and (= k +mg-op-gdn-l2norm-qk+) (< gi n-gdn) (>= p-l2 0))
                           (%write-compute-rec! tape nd +dev-disp-tg+ p-l2 (* 2 (u32vector-ref op 25)) n-acc 1 128 1 1 `((0 ,(vector-ref gdn-qkv gi)))
                             `((1 ,(u32vector-ref op 25)) (2 ,(u32vector-ref op 26)) (3 ,(quotient (u32vector-ref op 37) 4)) (4 ,(u32vector-ref op 33))))
                           (set! nd (+ nd 1)))
                          ((and (= k +mg-op-gdn-recurrence+) (< gi n-gdn) (>= p-rec 0))
                           (let ((nv (u32vector-ref op 26)) (dk (u32vector-ref op 27)))
                             (when (and cmp? (>= p-cmp 0))
                               (let ((ba-f (* 2 nv)))
                                 (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp ba-f 1 1 64 1 1 `((0 ,(vector-ref gdn-ba gi)) (1 ,plan-b)) `((2 ,ba-f))) (set! nd (+ nd 1))))
                             (%write-compute-rec! tape nd +dev-disp-tg+ p-rec nv (if (= dk 128) 2 1) 1 (if (= dk 128) 512 128) 1 1
                               `((0 ,(vector-ref gdn-qkv gi)) (1 ,(vector-ref gdn-ba gi)) (2 ,(hw (u32vector-ref op 9))) (3 ,(hw (u32vector-ref op 10)))
                                 (4 ,(hw (u32vector-ref op 11))) (5 ,(u32vector-ref op 3)) (6 ,(u32vector-ref op 4)) (13 ,plan-b))
                               `((7 ,(u32vector-ref op 25)) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,(u32vector-ref op 28)) (12 ,(u32vector-ref op 33))))
                             (set! nd (+ nd 1)) (set! gi (+ gi 1)))))))
                    (let ((ent (vector tape nd pos-offs))) (hash-put! cache key ent) ent))))
            (tape (vector-ref entry 0)) (nd (vector-ref entry 1)))
       (when cmp? (gpu-prog-write-u8! prog plan-b 0 plan-u8-opt +emmu-kv-plan-bytes+))
       (for-each (lambda (off) (%put-u32! tape off pos0)) (vector-ref entry 2))
       (let* ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd))
              (rc (if (>= tk 0) (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk) -3)))
         (when (= rc 0)
           (let ((ple (gpu-program-ple prog)) (wtoks (gpu-program-recur-wave-toks prog)))
             (when ple
               (do ((b 0 (+ b 1))) ((= b n-acc))
                 (set! (ple-host-state-x-tm2 ple) (ple-host-state-x-tm1 ple))
                 (set! (ple-host-state-x-tm1 ple) (s32vector-ref wtoks b)))))
           (set! (gpu-program-wave-gdn-readonly? prog) 0))
         rc)))))
(def (gpu-prog-recur-replay! prog n-acc (plan-u8-opt #f) (needs-compact? #f))
  (%run-recur-replay-core! prog n-acc #f plan-u8-opt needs-compact?))
(def (gpu-prog-recur-restore-and-replay! prog n-acc) (%run-recur-replay-core! prog n-acc #t #f #f))
;; Single-CB fused tree/partial wave commit: combines `mg_kv_compact_tree` +
;; recurrent restore blits + recurrent replay into ONE submitted tape & wait!
(def (gpu-prog-commit-wave-1cb! prog n-acc include-restore? plan-u8-opt needs-compact? run-replay?)
  (%ensure-recur-scanned! prog)
  (let* ((do-cmp? (and needs-compact? plan-u8-opt (>= (u8vector-length plan-u8-opt) +emmu-kv-plan-bytes+)))
         (do-rep? (and run-replay? (> n-acc 0) (pair? (gpu-program-recur-entries prog)))))
    (cond
      ((and (not do-cmp?) (not do-rep?)) 0)
      ((not do-cmp?) (%run-recur-replay-core! prog n-acc include-restore? #f #f))
      ((not do-rep?) (gpu-prog-compact-kv-plan! prog plan-u8-opt))
      ((or (not (gpu-program-recur-inputs-saved? prog)) (> n-acc (gpu-program-recur-wave-B prog))) -4)
      (else
       (when include-restore? (%ple-restore-host! prog))
       (let* ((ops     (%ensure-ops-vec! prog)) (nops (vector-length ops))
              (ro-m    (gpu-program-wave-gdn-readonly? prog))
              (ro?     (and ro-m (not (equal? ro-m 0))))
              (pos0    (gpu-program-recur-snap-pos0 prog))
              (plan-b  (%active-plan-buf prog))
              (comp?   (gpu-program-oopp-compacted? prog))
              (lkv     (gpu-program-layer-kv-pos prog))
              (alidx   (gpu-program-oopp-attn-lidx prog))
              (gdn-qkv (gpu-program-recur-gdn-qkv prog)) (gdn-ba (gpu-program-recur-gdn-ba prog))
              (n-gdn   (vector-length gdn-qkv))
              (rpairs  (if include-restore?
                         (let lp ((xs (gpu-program-recur-entries prog)) (acc '()))
                           (if (null? xs) (reverse acc)
                             (let ((e (car xs))) (if (and ro? (vector-ref e 2)) (lp (cdr xs) acc) (lp (cdr xs) (cons e acc))))))
                         '()))
              (p-kv    (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0))
              (p-cmp   (gpu-prog-resolve-pso! prog 1 "mg_compact_rows_by_plan" -1 0 0 0 0))
              (p-conv  (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
              (p-l2    (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
              (p-rec   (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0))
              (tape    (make-u8vector (* (+ (length rpairs) (* n-gdn 5) 48) +dev-disp-bytes+) 0))
              (nd 0) (gi 0) (qkv-i 0)
              (hw (lambda (w) (if (= w #xFFFFFFFF) +dev-buf-dummy+ (bitwise-ior +dev-buf-weight+ w)))))
         (set! (gpu-program-last-plan-linear? prog) #f)
         (gpu-prog-write-u8! prog plan-b 0 plan-u8-opt +emmu-kv-plan-bytes+)
         (for-each (lambda (e) (%write-blit-copy! tape nd (vector-ref e 1) (vector-ref e 0)) (set! nd (+ nd 1))) rpairs)
         (do ((i 0 (+ i 1))) ((= i nops))
           (let* ((op (vector-ref ops i)) (k (u32vector-ref op 0)))
             (cond
               ((and (= k +mg-op-qkv-prep+) (>= p-kv 0))
                (let* ((stride (* (u32vector-ref op 26) (u32vector-ref op 27)))
                       (pov (if (and comp? (< qkv-i (vector-length alidx))) (u32vector-ref lkv (vector-ref alidx qkv-i)) #xFFFFFFFF)))
                  (%write-compute-rec! tape nd +dev-disp-threads+ p-kv stride 1 1 256 1 1
                    `((0 ,(u32vector-ref op 4)) (1 ,(u32vector-ref op 5)) (2 ,plan-b))
                    `((3 ,stride) (4 ,(u32vector-ref op 29)) (5 ,pov)))
                  (set! qkv-i (+ qkv-i 1)) (set! nd (+ nd 1))))
               ((and (= k +mg-op-gdn-conv-silu+) (< gi n-gdn) (>= p-conv 0))
                (let ((nch (u32vector-ref op 25)) (sf (quotient (u32vector-ref op 37) 4)))
                  (when (>= p-cmp 0) (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp sf 1 1 256 1 1 `((0 ,(vector-ref gdn-qkv gi)) (1 ,plan-b)) `((2 ,sf))) (set! nd (+ nd 1)))
                  (%write-compute-rec! tape nd +dev-disp-threads+ p-conv nch 1 1 256 1 1 `((0 ,(vector-ref gdn-qkv gi)) (1 ,(u32vector-ref op 2)) (2 ,(hw (u32vector-ref op 9))) (6 ,plan-b)) `((3 ,nch) (4 ,sf) (5 ,n-acc) (7 0)))
                  (set! nd (+ nd 1))))
               ((and (= k +mg-op-gdn-l2norm-qk+) (< gi n-gdn) (>= p-l2 0))
                (%write-compute-rec! tape nd +dev-disp-tg+ p-l2 (* 2 (u32vector-ref op 25)) n-acc 1 128 1 1 `((0 ,(vector-ref gdn-qkv gi)))
                  `((1 ,(u32vector-ref op 25)) (2 ,(u32vector-ref op 26)) (3 ,(quotient (u32vector-ref op 37) 4)) (4 ,(u32vector-ref op 33))))
                (set! nd (+ nd 1)))
               ((and (= k +mg-op-gdn-recurrence+) (< gi n-gdn) (>= p-rec 0))
                (let ((nv (u32vector-ref op 26)) (dk (u32vector-ref op 27)))
                  (when (>= p-cmp 0) (let ((bf (* 2 nv))) (%write-compute-rec! tape nd +dev-disp-threads+ p-cmp bf 1 1 64 1 1 `((0 ,(vector-ref gdn-ba gi)) (1 ,plan-b)) `((2 ,bf))) (set! nd (+ nd 1))))
                  (%write-compute-rec! tape nd +dev-disp-tg+ p-rec nv (if (= dk 128) 2 1) 1 (if (= dk 128) 512 128) 1 1
                    `((0 ,(vector-ref gdn-qkv gi)) (1 ,(vector-ref gdn-ba gi)) (2 ,(hw (u32vector-ref op 9))) (3 ,(hw (u32vector-ref op 10)))
                      (4 ,(hw (u32vector-ref op 11))) (5 ,(u32vector-ref op 3)) (6 ,(u32vector-ref op 4)) (13 ,plan-b))
                    `((7 ,(u32vector-ref op 25)) (8 ,nv) (9 ,dk) (10 ,n-acc) (11 ,(u32vector-ref op 28)) (12 ,(u32vector-ref op 33))))
                  (set! nd (+ nd 1)) (set! gi (+ gi 1)))))))
         (let* ((tk (c-kont-gpu-dev-submit-tape (gpu-program-dev prog) tape nd))
                (rc (if (>= tk 0) (c-kont-gpu-dev-wait-ticket (gpu-program-dev prog) tk) -3)))
           (when (= rc 0) (set! (gpu-program-wave-gdn-readonly? prog) 0))
           rc))))))
(register-gpu-prog-staging-hooks! gpu-prog-load-library! gpu-prog-register-amx-pso!)
