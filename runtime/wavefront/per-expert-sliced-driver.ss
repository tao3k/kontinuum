;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 31: Per-Expert Sliced Active-Only Metal 3 Driver
;;; (`runtime/wavefront/per-expert-sliced-driver.ss`).
;;;
;;; Physically breaks the Apple Metal 3 / IOGPU Whole-Buffer Wiring Wall:
;;;   - Binds ALL dense model weights via dedicated exact-span `bit 62` zero-copy
;;;     `MTLBuffer` slices (`wholeFileChunksBound = 0`, ZERO coarse `256 MiB`
;;;     overlapping file chunks!).
;;;   - NEVER binds monolithic packed-3D `ffn_gate_up_exps.weight` /
;;;     `ffn_down_exps.weight` tensors (`monolithicExpsBound = 0`).
;;;   - Governs per-layer active expert residency strictly through Tier-1
;;;     `std/lease/per-expert-sliced-residency` (`C_cap <= min(E, 3*k)`),
;;;     retiring evicted slices via epoch-quiesced `bit 61` unbind
;;;     (releasing the `MTLBuffer` ARC reference once `completed_epoch >= retire_epoch`
;;;     while keeping clean read-only file pages warm in the OS file cache).
;;;   - Overlaps each layer's parallel Dense FFN (`CB B_L`) on the GPU while
;;;     Host waits for `Router Top-K` (`CB A_L`) and binds ONLY the active
;;;     expert slices into fused `CB C_L` (`MoE + Merge + Next Layer Attn+Router`).
;;;   - Supports BOTH `B = 1` decode (`0-ULP` ascending `k = 0..K-1` fold) and
;;;     `B > 1` prefill (micro-waves of `<= C_cap` experts, zero wired creep!).
;;;
;;; Strict Constitutional Boundaries:
;;;   - ZERO C/FFI imports (talks ONLY through `device-program.ss` & `graph-dispatch-encoder.ss`).
;;;   - ZERO model-name hardcodes, ZERO raw boxes/mutexes.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-blit-zero-256b!
                 pack-gpu-barrier-256b! tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 host-uma-probe-gguf-header-moe)
        :tao3k/kontinuum/std/lease/per-expert-sliced-residency
        "gguf-mmap-store.ss"
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-dispatch-mop.ss")

(export
  +lazy-expert-wid-base+
  current-per-expert-sliced-moe-mode
  current-per-expert-sliced-cap-per-layer
  gguf-header-requests-per-expert-sliced?
  gguf-store-supports-per-expert-sliced?
  (struct-out per-expert-sliced-layer)
  (struct-out per-expert-sliced-driver)
  per-expert-sliced-driver-create
  per-expert-sliced-driver-bind-hook
  per-expert-sliced-driver-finalize!
  per-expert-sliced-driver-for-prog
  per-expert-sliced-driver-close!
  per-expert-sliced-driver-stats
  per-expert-sliced-group-routing-runs
  per-expert-sliced-pack-microwave-tape!)

(declare (block) (standard-bindings) (extended-bindings))

(def +lazy-expert-wid-base+ #x01000000)
(def +ggml-type-q4-0+       2)
(def +ggml-type-q5-0+       6)
(def +ggml-type-q8-0+       8)
(def +ggml-type-q4-k+      12)
(def +max-prefill-pairs+    (* 2048 16))

;; Modes:
;;   'auto (default): enable per-expert sliced binding automatically on verified
;;                    fused-Q4_0 Sparse-MoE models (`ec > eu > 0`).
;;   #t / 'on:        force per-expert sliced binding on supported Sparse-MoE models.
;;   #f / 'off:       disable (monolithic packed baseline for A/B comparison).
(def current-per-expert-sliced-moe-mode      (make-parameter 'auto))
(def current-per-expert-sliced-cap-per-layer (make-parameter #f))

(def +sliced-drivers-by-prog+ (make-concurrent-table 16 eq? eq?-hash))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))

;; Bounded `<= 64 KiB` pre-mmap header check (`ZERO` mmap, `ZERO` Metal alloc):
;; returns `#t` when sliced mode is active AND GGUF header declares a Sparse-MoE.
(def (gguf-header-requests-per-expert-sliced? (gguf-path : :string)) => :boolean
  (let ((mode (current-per-expert-sliced-moe-mode)))
    (if (or (not mode) (eq? mode 'off))
      #f
      (let-values (((_arch ec eu) (host-uma-probe-gguf-header-moe gguf-path)))
        (and (fx> ec 0) (fx> eu 0) (fx< eu ec))))))

;; Pre-Metal structural verification on opened `gguf-mmap-store` (`0 B` GPU alloc!):
;; confirms supported quantized `ffn_gate_up_exps.weight` + `ffn_down_exps.weight` on layer 0.
(def (gguf-store-supports-per-expert-sliced? store) => :boolean
  (if (not store)
    #f
    (let-values (((p-dn _o2 gt-dn nb-dn) (gguf-mmap-store-tensor-span store "blk.0.ffn_down_exps.weight")))
      (and (string? p-dn) (> nb-dn 0)
           (or (fx= gt-dn +ggml-type-q4-0+) (fx= gt-dn +ggml-type-q5-0+) (fx= gt-dn +ggml-type-q8-0+)
               (fx= gt-dn +ggml-type-q4-k+) (fx= gt-dn 13) (fx= gt-dn 14))
           (let-values (((p-gu _o1 gt-gu nb-gu) (gguf-mmap-store-tensor-span store "blk.0.ffn_gate_up_exps.weight")))
             (if (and (string? p-gu) (> nb-gu 0))
               (or (fx= gt-gu +ggml-type-q4-0+) (fx= gt-gu +ggml-type-q4-k+))
               (let-values (((p-g _og gt-g nb-g) (gguf-mmap-store-tensor-span store "blk.0.ffn_gate_exps.weight"))
                            ((p-u _ou gt-u nb-u) (gguf-mmap-store-tensor-span store "blk.0.ffn_up_exps.weight")))
                 (and (string? p-g) (string? p-u) (> nb-g 0) (> nb-u 0) (fx= gt-g gt-u)
                      (or (fx= gt-g +ggml-type-q4-0+) (fx= gt-g +ggml-type-q8-0+)
                          (fx= gt-g +ggml-type-q4-k+) (fx= gt-g 13) (fx= gt-g 23))))))))))

(defstruct per-expert-sliced-layer
  ((layer-idx   : :fixnum)
   (router-op   : :fixnum)
   (router-end  : :fixnum) ;; exclusive end of `CB A_L` (`router-topk` + optional `pre_ffw_norm_2`)
   (dense-lo    : :fixnum)
   (dense-hi    : :fixnum)
   (moe-gu-op   : :fixnum)
   (moe-dn-op   : :fixnum)
   (merge-lo    : :fixnum)
   (b-hm        : :fixnum)
   (b-top-ids   : :fixnum)
   (b-top-w     : :fixnum)
   (b-moe-act   : :fixnum)
   (b-ym        : :fixnum)
   (H           : :fixnum)
   (ff-e        : :fixnum)
   (n-experts   : :fixnum)
   (top-k       : :fixnum)
   (act-kind    : :fixnum)
   (gu-path     : :string)
   (gu-base-off : :integer)
   (gu-stride   : :integer)
   (dn-path     : :string)
   (dn-base-off : :integer)
   (dn-stride   : :integer))
  transparent: #t
  final: #t)

(defstruct per-expert-sliced-driver
  (prog
   store
   tenc
   (lazy-rev        : :list)
   (lazy-vec        : :vector)
   (dense-wids-rev  : :list)
   (dense-bytes     : :integer)
   (unsupported?    : :boolean)
   (layers          : :vector)
   (cache           : :t)
   (pso-gu          : :fixnum)
   (pso-dn          : :fixnum)
   (pso-gu8         : :fixnum)
   (pso-dn8         : :fixnum)
   (pairs-buf       : :fixnum)
   (tmp-ids-u32     : :u32vector)
   (tmp-pairs-u32   : :u32vector)
   (work-tape-u8    : :u8vector)
   (work-tape-cap   : :fixnum)
   (wave-epoch      : :fixnum)
   (b1-waves        : :fixnum)
   (batch-waves     : :fixnum)
   (micro-waves     : :fixnum)
   (closed?         : :boolean))
  transparent: #t)

(def (per-expert-sliced-driver-create prog store) => per-expert-sliced-driver
  (make-per-expert-sliced-driver
    prog store #f '() (make-vector 0 #f) '() 0 #f (make-vector 0 #f) #f
    -1 -1 -1 -1 -1 (make-u32vector 512 0) (make-u32vector +max-prefill-pairs+ 0)
    (make-u8vector (* 128 +dev-disp-bytes+) 0) 128 0 0 0 0 #f))

;; Pure-Scheme `current-gpu-prog-bind-weight-hook` closure:
;;   - Dense tensors -> dedicated exact-span `bit 62` zero-copy slice (`wholeFileChunksBound = 0`).
;;   - MoE `_exps` tensors -> lazy metadata entry (`monolithicExpsBound = 0`, ZERO Metal call!).
(def (per-expert-sliced-driver-bind-hook (drv : per-expert-sliced-driver))
  (lambda (prog tensor-name)
    (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
      (cond
        ((or (not path) (<= nb 0)) -1)
        ((or (%str-suffix? tensor-name "ffn_gate_up_exps.weight")
             (%str-suffix? tensor-name "ffn_down_exps.weight"))
         (unless (fx= gt +ggml-type-q4-0+)
           (set! (per-expert-sliced-driver-unsupported? drv) #t))
         (let* ((idx (length (per-expert-sliced-driver-lazy-rev drv)))
                (rec (vector tensor-name path off gt nb)))
           (set! (per-expert-sliced-driver-lazy-rev drv)
             (cons rec (per-expert-sliced-driver-lazy-rev drv)))
           (fx+ +lazy-expert-wid-base+ idx)))
        (else
         (let ((wid (gpu-prog-bind-file-slice! prog path off nb)))
           (when (fx>= wid 0)
             (gpu-prog-record-weight-dtype! prog wid gt)
             (set! (per-expert-sliced-driver-dense-wids-rev drv)
               (cons wid (per-expert-sliced-driver-dense-wids-rev drv)))
             (set! (per-expert-sliced-driver-dense-bytes drv)
               (+ (per-expert-sliced-driver-dense-bytes drv) nb)))
           wid))))))

(def (%ensure-work-tape! (drv : per-expert-sliced-driver) (need-recs : :fixnum)) => :u8vector
  (if (fx<= need-recs (per-expert-sliced-driver-work-tape-cap drv))
    (per-expert-sliced-driver-work-tape-u8 drv)
    (let* ((nc (let lp ((c (fxmax 64 (per-expert-sliced-driver-work-tape-cap drv))))
                 (if (fx>= c need-recs) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (per-expert-sliced-driver-work-tape-u8 drv) nt)
      (set! (per-expert-sliced-driver-work-tape-cap drv) nc)
      nt)))

(def (%ensure-pairs-capacity! (drv : per-expert-sliced-driver) (need-u32 : :fixnum)) => :void
  (let* ((old-pu (per-expert-sliced-driver-tmp-pairs-u32 drv))
         (cur    (u32vector-length old-pu)))
    (when (fx> need-u32 cur)
      (let* ((prog   (per-expert-sliced-driver-prog drv))
             (old-id (per-expert-sliced-driver-pairs-buf drv))
             (nc     (let lp ((c (fxmax +max-prefill-pairs+ cur)))
                       (if (fx>= c need-u32) c (lp (fx* c 2)))))
             (new-pu (make-u32vector nc 0))
             (new-id (gpu-prog-alloc-raw-buf! prog (fx* nc 4) 0)))
        (when (fx< new-id 0)
          (error "per-expert-sliced-driver: failed to grow pairs staging buffer" nc))
        (do ((k 0 (fx+ k 1))) ((fx>= k 16)) (u32vector-set! new-pu k k))
        (gpu-prog-write-u32! prog new-id 0 new-pu 16)
        (when (fx>= old-id 0) (gpu-prog-free-buf! prog old-id))
        (set! (per-expert-sliced-driver-tmp-pairs-u32 drv) new-pu)
        (set! (per-expert-sliced-driver-pairs-buf drv) new-id)))))

(def (%lookup-lazy-tensor (drv : per-expert-sliced-driver) (wid : :fixnum))
  (let* ((v   (per-expert-sliced-driver-lazy-vec drv))
         (idx (fx- wid +lazy-expert-wid-base+)))
    (and (fx>= idx 0) (fx< idx (vector-length v)) (vector-ref v idx))))

(def (%materialize-layer-experts!
       (drv : per-expert-sliced-driver)
       (lay : per-expert-sliced-layer)
       (experts : :list)
       (submit-ep : :fixnum)
       (in-flight? : :boolean)) => :void
  (let ((prog  (per-expert-sliced-driver-prog drv))
        (cache (:- (per-expert-sliced-driver-cache drv) per-expert-sliced-cache))
        (li    (per-expert-sliced-layer-layer-idx lay))
        (gp    (per-expert-sliced-layer-gu-path lay))
        (gb    (per-expert-sliced-layer-gu-base-off lay))
        (gs    (per-expert-sliced-layer-gu-stride lay))
        (dp    (per-expert-sliced-layer-dn-path lay))
        (db    (per-expert-sliced-layer-dn-base-off lay))
        (ds    (per-expert-sliced-layer-dn-stride lay)))
    (let-values (((_hits misses evicts)
                  (per-expert-sliced-cache-plan-wave! cache li experts submit-ep in-flight?)))
      ;; Retire evicted slices first via epoch-quiesced `bit 61` unbind (`MTLPurgeableStateEmpty`)!
      (for-each
        (lambda (ev)
          (let ((e (:- ev per-expert-slice-entry)))
            (gpu-prog-unbind-weight-slice! prog (per-expert-slice-entry-gu-wid e))
            (gpu-prog-unbind-weight-slice! prog (per-expert-slice-entry-dn-wid e))))
        evicts)
      ;; Bind cold-miss experts ONLY for `[base + e*stride, stride)` via `bit 62` dedicated slice!
      (for-each
        (lambda (mp)
          (let* ((eid  (car mp))
                 (slot (cdr mp))
                 (gwid (gpu-prog-bind-file-slice! prog gp (+ gb (* eid gs)) gs))
                 (dwid (gpu-prog-bind-file-slice! prog dp (+ db (* eid ds)) ds)))
            (when (or (fx< gwid 0) (fx< dwid 0))
              (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
              (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
              (error "per-expert-sliced-driver: bit-62 slice bind failed" li eid gwid dwid))
            (per-expert-sliced-cache-install-slot! cache li slot eid gwid dwid submit-ep)))
        misses)))
  (void))

;; Emit `B = 1` fused `CB C_L`:
;;   - When `K <= 8` and 8-slice PSOs are resolved: ONLY 2 dispatches (`mg_moe_gu_8slice_q4_0`
;;     + 8-warp `256t` `mg_moe_down_8slice_q4_0`, 128 B SRAM literal `0-ULP` ascending fold)!
;;   - Fallback `K > 8`: `2*K` per-expert dispatches.
;; Followed by compiled/patched tail `[merge-lo, tail-end)` in the SAME `MTLCommandBuffer`!
(def (%submit-layer-b1-fused!
       (drv : per-expert-sliced-driver)
       (enc : graph-tape-encoder)
       (lay : per-expert-sliced-layer)
       (eids-list : :list)
       (tail-end : :fixnum)
       (pos0 : :fixnum)
       (lm? : :boolean)
       (akb : :fixnum)) => :fixnum
  (let* ((prog  (per-expert-sliced-driver-prog drv))
         (cache (:- (per-expert-sliced-driver-cache drv) per-expert-sliced-cache))
         (li    (per-expert-sliced-layer-layer-idx lay))
         (K     (length eids-list))
         (H     (per-expert-sliced-layer-H lay))
         (ff-e  (per-expert-sliced-layer-ff-e lay))
         (act   (per-expert-sliced-layer-act-kind lay))
         (p-gu  (per-expert-sliced-driver-pso-gu drv))
         (p-dn  (per-expert-sliced-driver-pso-dn drv))
         (p-gu8 (per-expert-sliced-driver-pso-gu8 drv))
         (p-dn8 (per-expert-sliced-driver-pso-dn8 drv))
         (use8? (and (fx> K 0) (fx<= K 8) (fx>= p-gu8 0) (fx>= p-dn8 0)))
         (pbuf  (%h-dev (per-expert-sliced-driver-pairs-buf drv)))
         (h-hm  (%h-dev (per-expert-sliced-layer-b-hm lay)))
         (h-ma  (%h-dev (per-expert-sliced-layer-b-moe-act lay)))
         (h-tw  (%h-dev (per-expert-sliced-layer-b-top-w lay)))
         (h-ym  (%h-dev (per-expert-sliced-layer-b-ym lay)))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4)))
    (let-values (((tail-u8 tail-nd _sr _tail-c?)
                  (graph-tape-compile-or-patch-concurrent-range!
                    enc (per-expert-sliced-layer-merge-lo lay) tail-end 1 pos0 lm? akb)))
      (let* ((moe-nd (if use8? 2 (fx* 2 K)))
             (tot-nd (fx+ moe-nd tail-nd))
             (tape   (%ensure-work-tape! drv tot-nd))
             (ents   (list->vector
                       (map (lambda (eid)
                              (:- (per-expert-sliced-cache-lookup cache li eid)
                                  per-expert-slice-entry))
                            eids-list))))
        (if use8?
          (let* ((gu-w (lambda (j)
                         (%h-w (per-expert-slice-entry-gu-wid
                                 (vector-ref ents (if (fx< j K) j 0))))))
                 (dn-w (lambda (j)
                         (%h-w (per-expert-slice-entry-dn-wid
                                 (vector-ref ents (if (fx< j K) j 0)))))))
            ;; 1. Single-dispatch 8-slice Gate+Up (`10 <= 12` bufs, `grid=(ceil(ff_e/4), K, 1)`, `64t`)
            (pack-gpu-dispatch-256b!
              tape 0 +dev-disp-tg+ p-gu8 gx-gu K 1 64 1 1
              (list (list 0 (gu-w 0)) (list 1 (gu-w 1)) (list 2 (gu-w 2)) (list 3 (gu-w 3))
                    (list 4 (gu-w 4)) (list 5 (gu-w 5)) (list 6 (gu-w 6)) (list 7 (gu-w 7))
                    (list 8 h-hm) (list 9 h-ma))
              (list (list 10 H) (list 11 ff-e) (list 12 act)))
            ;; 2. Single-dispatch 8-slice 8-warp Down-Accum (`11 <= 12` bufs, `256t`, 128 B SRAM fold)
            (pack-gpu-dispatch-256b!
              tape 1 +dev-disp-tg+ p-dn8 gx-dn 1 1 256 1 1
              (list (list 0 (dn-w 0)) (list 1 (dn-w 1)) (list 2 (dn-w 2)) (list 3 (dn-w 3))
                    (list 4 (dn-w 4)) (list 5 (dn-w 5)) (list 6 (dn-w 6)) (list 7 (dn-w 7))
                    (list 8 h-ma) (list 9 h-tw) (list 10 h-ym))
              (list (list 11 H) (list 12 ff-e) (list 13 K))))
          (begin
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((ent (vector-ref ents k)))
                (pack-gpu-dispatch-256b!
                  tape k +dev-disp-tg+ p-gu gx-gu 1 1 64 1 1
                  (list (list 0 (%h-w (per-expert-slice-entry-gu-wid ent)))
                        (list 1 h-hm) (list 2 h-ma) (list 3 pbuf (fx* k 4)))
                  (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act)))))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((ent (vector-ref ents k)))
                (pack-gpu-dispatch-256b!
                  tape (fx+ K k) +dev-disp-tg+ p-dn gx-dn 1 1 32 1 1
                  (list (list 0 (%h-w (per-expert-slice-entry-dn-wid ent)))
                        (list 1 h-ma) (list 2 h-tw) (list 3 h-ym) (list 4 pbuf (fx* k 4)))
                  (list (list 5 H) (list 6 ff-e) (list 7 K) (list 8 (if (fx= k 0) 0 1))))))))
        ;; 3. Append compiled/patched Merge + Next Layer Attn + Next Router (or LM Head)
        (when (fx> tail-nd 0)
          (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                             tape (fx* moe-nd +dev-disp-bytes+)))
        (gpu-prog-submit-tape! prog tape tot-nd 0)))))

;; Pack one `B > 1` prefill micro-wave into `tape`:
;;   - When `concurrent-gu? = #t` and `n-runs >= 2`: emits ALL `n-runs` `p-gu` dispatches FIRST
;;     with `tape-record-set-concurrent!` (`MTLDispatchTypeConcurrent`, 0 inter-expert barriers
;;     because every `(b, k)` row in `h-ma` is strictly disjoint across experts!), followed by
;;     ONE explicit `pack-gpu-barrier-256b!` and deterministic ascending-order serial `p-dn` fold
;;     (`0-ULP` identical `h-ym` accumulation on shared tokens!).
;;   - Returns total record count written (`moe-nd`).
(def (per-expert-sliced-pack-microwave-tape!
       (tape : :u8vector) (wi : :fixnum) (runs-ord : :list)
       (gu-wids : :vector) (dn-wids : :vector)
       (p-gu : :fixnum) (p-dn : :fixnum) (gx-gu : :fixnum) (gx-dn : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum) (K : :fixnum) (act : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum) (pbuf : :fixnum)
       concurrent-gu?: (conc-gu? : :boolean := #t)) => :fixnum
  (let* ((n-runs (length runs-ord))
         (ri     0)
         (use-c? (and conc-gu? (fx>= n-runs 2))))
    (when (fx= wi 0)
      (pack-gpu-blit-zero-256b! tape 0 h-ym (fx* B H 4) 0)
      (set! ri 1))
    (if use-c?
      (begin
        ;; Phase 1: barrier-free concurrent `p-gu` fanout across disjoint `(b, k)` rows in `h-ma`
        (let lp ((xs runs-ord) (idx 0))
          (when (pair? xs)
            (let* ((rn  (car xs))
                   (st  (:- (vector-ref rn 1) :fixnum))
                   (cnt (:- (vector-ref rn 2) :fixnum)))
              (pack-gpu-dispatch-256b!
                tape ri +dev-disp-tg+ p-gu gx-gu cnt 1 64 1 1
                (list (list 0 (%h-w (:- (vector-ref gu-wids idx) :fixnum)))
                      (list 1 h-hm) (list 2 h-ma) (list 3 pbuf (fx* st 4)))
                (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act)))
              (tape-record-set-concurrent! tape ri #t)
              (set! ri (fx+ ri 1))
              (lp (cdr xs) (fx+ idx 1)))))
        ;; Phase 2: single explicit barrier before deterministic serial `p-dn` fold into `h-ym`
        (pack-gpu-barrier-256b! tape ri)
        (set! ri (fx+ ri 1))
        ;; Phase 3: ascending `runs-ord` serial `p-dn` fold (`0-ULP` FP32 order preservation)
        (let lp ((xs runs-ord) (idx 0))
          (when (pair? xs)
            (let* ((rn  (car xs))
                   (st  (:- (vector-ref rn 1) :fixnum))
                   (cnt (:- (vector-ref rn 2) :fixnum)))
              (pack-gpu-dispatch-256b!
                tape ri +dev-disp-tg+ p-dn gx-dn cnt 1 32 1 1
                (list (list 0 (%h-w (:- (vector-ref dn-wids idx) :fixnum)))
                      (list 1 h-ma) (list 2 h-tw) (list 3 h-ym) (list 4 pbuf (fx* st 4)))
                (list (list 5 H) (list 6 ff-e) (list 7 K) (list 8 1)))
              (set! ri (fx+ ri 1))
              (lp (cdr xs) (fx+ idx 1))))))
      (let lp ((xs runs-ord) (idx 0))
        (when (pair? xs)
          (let* ((rn  (car xs))
                 (st  (:- (vector-ref rn 1) :fixnum))
                 (cnt (:- (vector-ref rn 2) :fixnum)))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-gu gx-gu cnt 1 64 1 1
              (list (list 0 (%h-w (:- (vector-ref gu-wids idx) :fixnum)))
                    (list 1 h-hm) (list 2 h-ma) (list 3 pbuf (fx* st 4)))
              (list (list 4 H) (list 5 ff-e) (list 6 K) (list 7 act)))
            (set! ri (fx+ ri 1))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-dn gx-dn cnt 1 32 1 1
              (list (list 0 (%h-w (:- (vector-ref dn-wids idx) :fixnum)))
                    (list 1 h-ma) (list 2 h-tw) (list 3 h-ym) (list 4 pbuf (fx* st 4)))
              (list (list 5 H) (list 6 ff-e) (list 7 K) (list 8 1)))
            (set! ri (fx+ ri 1))
            (lp (cdr xs) (fx+ idx 1))))))
    ri))

;; Group `(b << 8) | k` pairs by expert ID via CLOS-MOP `SlicedMoeWavePolicy.`
;; (`WavefrontBusinessInterfaceAndMopRefutationLaw.lean` R1): suppresses duplicate
;; `(b, eid)` pairs so non-atomic `mg_moe_down_slice_q4_0` is provably WAW-free!
(def (per-expert-sliced-group-routing-runs
       (B : :fixnum) (K : :fixnum) (ids-u32 : :u32vector)
       policy: (pol SlicedMoeWavePolicy.))
  (wavefront-sanitize-moe-runs/fast pol B K ids-u32))

;; Execute arbitrary `B > 1` prefill layer in bounded micro-waves (`<= C_cap` experts/wave)
;; so even `B = 64` touching all 128 experts NEVER exceeds `C_cap` live wired slices!
(def (%submit-layer-batch-microwaves!
       (drv : per-expert-sliced-driver)
       (enc : graph-tape-encoder)
       (lay : per-expert-sliced-layer)
       (B : :fixnum)
       (ids-u32 : :u32vector)
       (tail-end : :fixnum)
       (pos0 : :fixnum)
       (lm? : :boolean)
       (akb : :fixnum)
       (tk-B : :fixnum))
  (let* ((prog  (per-expert-sliced-driver-prog drv))
         (cache (:- (per-expert-sliced-driver-cache drv) per-expert-sliced-cache))
         (li    (per-expert-sliced-layer-layer-idx lay))
         (K     (per-expert-sliced-layer-top-k lay))
         (H     (per-expert-sliced-layer-H lay))
         (ff-e  (per-expert-sliced-layer-ff-e lay))
         (act   (per-expert-sliced-layer-act-kind lay))
         (p-gu  (per-expert-sliced-driver-pso-gu drv))
         (p-dn  (per-expert-sliced-driver-pso-dn drv))
         (pbuf-id (per-expert-sliced-driver-pairs-buf drv))
         (pbuf  (%h-dev pbuf-id))
         (h-hm  (%h-dev (per-expert-sliced-layer-b-hm lay)))
         (h-ma  (%h-dev (per-expert-sliced-layer-b-moe-act lay)))
         (h-tw  (%h-dev (per-expert-sliced-layer-b-top-w lay)))
         (h-ym  (%h-dev (per-expert-sliced-layer-b-ym lay)))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4)))
    (let-values (((by-exp raw-es-ord _sup)
                  (per-expert-sliced-group-routing-runs B K ids-u32)))
    ;; Overlap micro-wave 0 expert materialization & `pairs-buf` packing WITH GPU Dense FFN `tk-B`
    ;; (`pairs-buf` is disjoint from Dense FFN `d-lo..d-hi`):
    ;;   - `nw == 1`: defer reaping `tk-B` across the layer boundary just like `B = 1` (`2L -> L` waits!).
    ;;   - `nw > 1`: submit micro-wave 0 onto Metal's serial FIFO queue behind `tk-B`, then reap `tk-B`
    ;;     (`0 us` already retired!) when draining micro-wave 0.
    (let* ((waves (per-expert-sliced-cache-partition-waves cache raw-es-ord))
           (nw    (length waves)))
      (%ensure-pairs-capacity! drv (fx+ 16 (fx* B K)))
      (let* ((pbuf-id (per-expert-sliced-driver-pairs-buf drv))
             (pbuf    (%h-dev pbuf-id))
             (pu32    (per-expert-sliced-driver-tmp-pairs-u32 drv)))
        (let lp ((ws waves) (wi 0) (pend-B tk-B))
        (let* ((w-eids (car ws))
               (last?  (fx= (fx+ wi 1) nw))
               (ep     (fx+ (per-expert-sliced-driver-wave-epoch drv) 1)))
          (set! (per-expert-sliced-driver-wave-epoch drv) ep)
          (set! (per-expert-sliced-driver-micro-waves drv)
            (fx+ (per-expert-sliced-driver-micro-waves drv) 1))
          (%materialize-layer-experts! drv lay w-eids ep (fx>= pend-B 0))
          ;; Pack all `(b, k)` pairs for this micro-wave into `pairs-buf` (offset >= 16 to keep B=1 prefix intact!)
          (let ((off-u32 16)
                (runs    '()))
            (for-each
              (lambda (eid)
                (let* ((ps  (reverse (hash-get by-exp eid)))
                       (cnt (length ps))
                       (st  off-u32))
                  (for-each
                    (lambda (pk)
                      (u32vector-set! pu32 off-u32 pk)
                      (set! off-u32 (fx+ off-u32 1)))
                    ps)
                  (set! runs (cons (vector eid st cnt) runs))))
              w-eids)
            (when (fx> off-u32 16)
              (gpu-prog-write-u32! prog pbuf-id 0 pu32 off-u32))
            (let* ((runs-ord (reverse runs))
                   (n-runs   (length runs-ord))
                   (z-nd     (if (fx= wi 0) 1 0))
                   (bar-nd   (if (fx>= n-runs 2) 1 0))
                   (moe-nd   (fx+ z-nd (fx+ (fx* 2 n-runs) bar-nd)))
                   (gu-wids  (make-vector n-runs -1))
                   (dn-wids  (make-vector n-runs -1)))
              (let lp ((xs runs-ord) (idx 0))
                (when (pair? xs)
                  (let ((ent (:- (per-expert-sliced-cache-lookup cache li (vector-ref (car xs) 0))
                                 per-expert-slice-entry)))
                    (vector-set! gu-wids idx (per-expert-slice-entry-gu-wid ent))
                    (vector-set! dn-wids idx (per-expert-slice-entry-dn-wid ent))
                    (lp (cdr xs) (fx+ idx 1)))))
              (let-values (((tail-u8 tail-nd _sr _tail-c?)
                            (if last?
                              (graph-tape-compile-or-patch-concurrent-range!
                                enc (per-expert-sliced-layer-merge-lo lay) tail-end B pos0 lm? akb)
                              (values #f 0 0 #f))))
                (let* ((tot-nd (fx+ moe-nd tail-nd))
                       (tape   (%ensure-work-tape! drv tot-nd)))
                  (per-expert-sliced-pack-microwave-tape!
                    tape wi runs-ord gu-wids dn-wids p-gu p-dn gx-gu gx-dn
                    B H ff-e K act h-hm h-ma h-tw h-ym pbuf concurrent-gu?: #t)
                  (when (and last? (fx> tail-nd 0))
                    (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                                       tape (fx* moe-nd +dev-disp-bytes+)))
                  (let ((tk (gpu-prog-submit-tape! prog tape tot-nd 0)))
                    (if last?
                      (values tk pend-B)
                      (begin
                        ;; Drain immediately before next micro-wave so cold slices unwire;
                        ;; `pend-B` already retired before `tk` on Metal's serial queue -> 0 us reap!
                        ;; Both tickets are retired (0 in flight) -> safe quiescent ticket release!
                        (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                        (when (fx>= pend-B 0) (gpu-prog-wait-ticket! prog pend-B))
                        (when (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0)
                          (gpu-prog-release-tickets! prog))
                        (per-expert-sliced-cache-complete-epoch! cache ep)
                        (lp (cdr ws) (fx+ wi 1) -1)))))))))))))))

;; Master overlapped range executor (`A_L -> B_L (GPU Dense FFN) || wait(A_L) -> C_L`).
(def (%sliced-submit-range!
       (drv : per-expert-sliced-driver)
       (enc : graph-tape-encoder)
       (op-start : :fixnum)
       (op-end : :fixnum)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lmhead : :fixnum)
       (akb : :fixnum)) => :fixnum
  (let* ((lays (per-expert-sliced-driver-layers drv))
         (nl   (vector-length lays))
         (lm?  (not (fx= run-lmhead 0))))
    ;; Collect subset of MoE layers strictly inside `[op-start, op-end)`.
    (let ((in-lays
            (let lp ((i 0) (acc '()))
              (if (fx>= i nl)
                (reverse acc)
                (let ((ly (:- (vector-ref lays i) per-expert-sliced-layer)))
                  (if (and (fx>= (per-expert-sliced-layer-router-op ly) op-start)
                           (fx< (per-expert-sliced-layer-moe-dn-op ly) op-end))
                    (lp (fx+ i 1) (cons ly acc))
                    (lp (fx+ i 1) acc)))))))
      (if (null? in-lays)
        (graph-tape-submit-range-raw! enc op-start op-end B pos0 run-lmhead akb)
        (let* ((prog  (per-expert-sliced-driver-prog drv))
               (cache (:- (per-expert-sliced-driver-cache drv) per-expert-sliced-cache))
               (lvec  (list->vector in-lays))
               (m     (vector-length lvec))
               (lay0  (:- (vector-ref lvec 0) per-expert-sliced-layer))
               (tk-A  (graph-tape-submit-range-raw!
                        enc op-start (per-expert-sliced-layer-router-end lay0) B pos0 0 akb)))
          (if (fx= B 1)
            (set! (per-expert-sliced-driver-b1-waves drv) (fx+ (per-expert-sliced-driver-b1-waves drv) 1))
            (set! (per-expert-sliced-driver-batch-waves drv) (fx+ (per-expert-sliced-driver-batch-waves drv) 1)))
          (let lp ((idx 0) (cur-A tk-A) (prev-B -1))
            (if (or (fx< cur-A 0) (fx>= idx m))
              (begin
                ;; Reap final `prev-B` cleanly before returning final `cur-A` (`0 us` if completed!)
                (when (and (fx>= prev-B 0) (fx>= cur-A 0))
                  (gpu-prog-wait-ticket! prog prev-B))
                cur-A)
              (let* ((lay  (:- (vector-ref lvec idx) per-expert-sliced-layer))
                     (d-lo (per-expert-sliced-layer-dense-lo lay))
                     (d-hi (per-expert-sliced-layer-dense-hi lay))
                     (last? (fx= (fx+ idx 1) m))
                     (tail-end (if last? op-end
                                 (per-expert-sliced-layer-router-end
                                   (:- (vector-ref lvec (fx+ idx 1)) per-expert-sliced-layer))))
                     ;; 1. Queue parallel Dense FFN (`CB B_L`) BEFORE waiting `cur-A` -> GPU stays 100% busy!
                     (tk-B (if (fx< d-lo d-hi)
                             (graph-tape-submit-range-raw! enc d-lo d-hi B pos0 0 akb)
                             -1))
                     (wrc  (gpu-prog-wait-ticket! prog cur-A)))
                ;; Reap `prev-B` AFTER `cur-A` (`CB C_{L-1}`) has already completed -> 0 us non-blocking reap!
                (when (fx>= prev-B 0) (gpu-prog-wait-ticket! prog prev-B))
                (if (not (fx= wrc 0))
                  (begin (when (fx>= tk-B 0) (gpu-prog-wait-ticket! prog tk-B)) -1)
                  (let* ((K    (per-expert-sliced-layer-top-k lay))
                         (need (fx* B K))
                         (ids  (if (fx<= need (u32vector-length (per-expert-sliced-driver-tmp-ids-u32 drv)))
                                 (per-expert-sliced-driver-tmp-ids-u32 drv)
                                 (let ((nv (make-u32vector need 0)))
                                   (set! (per-expert-sliced-driver-tmp-ids-u32 drv) nv)
                                   nv))))
                    (per-expert-sliced-cache-complete-epoch! cache (per-expert-sliced-driver-wave-epoch drv))
                    (gpu-prog-read-u32! prog (per-expert-sliced-layer-b-top-ids lay) 0 ids need)
                    (if (fx= B 1)
                      (let* ((ep    (fx+ (per-expert-sliced-driver-wave-epoch drv) 1))
                             (eids  (let elp ((k 0) (acc '()))
                                      (if (fx>= k K) (reverse acc)
                                        (elp (fx+ k 1) (cons (u32vector-ref ids k) acc))))))
                        (set! (per-expert-sliced-driver-wave-epoch drv) ep)
                        (%materialize-layer-experts! drv lay eids ep (fx>= tk-B 0))
                        (let ((tk-C (%submit-layer-b1-fused! drv enc lay eids tail-end pos0 (and last? lm?) akb)))
                          ;; Defer reaping `tk-B` until `tk-C` completes on next layer (cuts waits 60 -> 30)!
                          (lp (fx+ idx 1) tk-C tk-B)))
                      (let-values (((tk-C rem-B)
                                    (%submit-layer-batch-microwaves!
                                      drv enc lay B ids tail-end pos0 (and last? lm?) akb tk-B)))
                        (lp (fx+ idx 1) tk-C rem-B)))))))))))))

;; Scan compiled ops, validate hardware certification (`Theorem ES-1d`), allocate
;; `4 KiB` pairs buffer + sliced PSOs, and install range-submit hook on `tenc`.
;; Returns `#t` if certified & installed, or raises fail-closed error if invariant breached!
(def (per-expert-sliced-driver-finalize!
       (drv : per-expert-sliced-driver)
       (tenc : graph-tape-encoder)) => :boolean
  (let* ((prog (per-expert-sliced-driver-prog drv))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (lvec (list->vector (reverse (per-expert-sliced-driver-lazy-rev drv)))))
    (set! (per-expert-sliced-driver-tenc drv) tenc)
    (set! (per-expert-sliced-driver-lazy-vec drv) lvec)
    (when (per-expert-sliced-driver-unsupported? drv)
      (error "per-expert-sliced-driver-finalize!: unsupported non-Q4_0 MoE expert tensor"))
    (let ((found '()) (li 0))
      (let lp ((i 0))
        (when (fx< i nops)
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-router-topk+)
            (let* ((b-ids (u32vector-ref meta 2))
                   (b-w   (u32vector-ref meta 3))
                   (H     (u32vector-ref meta 25))
                   (E     (u32vector-ref meta 26))
                   (K     (u32vector-ref meta 27))
                   ;; Scan forward within this layer for `moe-gu` and `moe-down-acc`
                   (gu-op (let f ((j (fx+ i 1)))
                            (if (fx>= j nops) -1
                              (begin (gpu-prog-read-op prog j meta)
                                     (cond ((fx= (u32vector-ref meta 0) +mg-op-moe-gu+) j)
                                           ((fx= (u32vector-ref meta 0) +mg-op-router-topk+) -1)
                                           (else (f (fx+ j 1))))))))
                   (dn-op (if (fx>= gu-op 0)
                            (let f ((j (fx+ gu-op 1)))
                              (if (fx>= j nops) -1
                                (begin (gpu-prog-read-op prog j meta)
                                       (cond ((fx= (u32vector-ref meta 0) +mg-op-moe-down-acc+) j)
                                             ((fx= (u32vector-ref meta 0) +mg-op-router-topk+) -1)
                                             (else (f (fx+ j 1)))))))
                            -1)))
              (when (and (fx>= gu-op 0) (fx>= dn-op 0))
                (gpu-prog-read-op prog gu-op meta)
                (let* ((b-hm  (u32vector-ref meta 1))
                       (b-ma  (u32vector-ref meta 3))
                       (gu-w0 (u32vector-ref meta 9))
                       (ff-e  (u32vector-ref meta 26))
                       (act   (u32vector-ref meta 28))
                       (gu-lt (%lookup-lazy-tensor drv gu-w0)))
                  (gpu-prog-read-op prog dn-op meta)
                  (let* ((b-ym  (u32vector-ref meta 4))
                         (dn-w0 (u32vector-ref meta 9))
                         (dn-lt (%lookup-lazy-tensor drv dn-w0)))
                    (unless (and gu-lt dn-lt)
                      (error "per-expert-sliced-driver-finalize!: monolithic MoE tensor bound while sliced"
                             li gu-w0 dn-w0))
                    (let* ((gu-nb  (vector-ref gu-lt 4))
                           (dn-nb  (vector-ref dn-lt 4))
                           (gu-st  (quotient gu-nb E))
                           (dn-st  (quotient dn-nb E))
                           ;; Include `pre_ffw_norm_2` (op right after `router-topk` writing `b-hm`) in `CB A_L`!
                           (r-end  (if (and (fx< (fx+ i 1) gu-op)
                                            (begin (gpu-prog-read-op prog (fx+ i 1) meta)
                                                   (and (fx= (u32vector-ref meta 0) +mg-op-rmsnorm+)
                                                        (fx= (u32vector-ref meta 2) b-hm))))
                                     (fx+ i 2) (fx+ i 1))))
                      (set! found
                        (cons (make-per-expert-sliced-layer
                                li i r-end r-end gu-op gu-op dn-op (fx+ dn-op 1)
                                b-hm b-ids b-w b-ma b-ym H ff-e E K act
                                (vector-ref gu-lt 1) (vector-ref gu-lt 2) gu-st
                                (vector-ref dn-lt 1) (vector-ref dn-lt 2) dn-st)
                              found))
                      (set! li (fx+ li 1))))))
              (lp (if (fx>= dn-op 0) (fx+ dn-op 1) (fx+ i 1))))
            (lp (fx+ i 1)))))
      (let* ((ord  (list->vector (reverse found)))
             (nl   (vector-length ord)))
        (when (fx<= nl 0)
          (error "per-expert-sliced-driver-finalize!: zero sliced MoE layers discovered"))
        (let* ((lay0  (:- (vector-ref ord 0) per-expert-sliced-layer))
               (E     (per-expert-sliced-layer-n-experts lay0))
               (K     (per-expert-sliced-layer-top-k lay0))
               (sbyte (+ (per-expert-sliced-layer-gu-stride lay0)
                         (per-expert-sliced-layer-dn-stride lay0)))
               (dmib  (quotient (+ (per-expert-sliced-driver-dense-bytes drv) 1048575) 1048576))
               (cache (create-per-expert-sliced-cache
                        nl E K
                        cap-per-layer:      (current-per-expert-sliced-cap-per-layer)
                        expert-slice-bytes: sbyte
                        dense-and-kv-mib:   dmib))
               (cert  (per-expert-sliced-cache-certify cache))
               (p-gu  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_slice_q4_0" -1 0 0 0 0))
               (p-dn  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_slice_q4_0" -1 0 0 0 0))
               (p-gu8 (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_8slice_q4_0" -1 0 0 0 0))
               (p-dn8 (gpu-prog-resolve-pso! prog 1 "mg_moe_down_8slice_q4_0" -1 0 0 0 0))
               (pbuf  (gpu-prog-alloc-raw-buf! prog (fx* +max-prefill-pairs+ 4) 0)))
          (unless (and (per-expert-sliced-certificate-certified? cert)
                       (fx>= p-gu 0) (fx>= p-dn 0) (fx>= p-gu8 0) (fx>= p-dn8 0) (fx>= pbuf 0))
            (when (fx>= pbuf 0) (gpu-prog-free-buf! prog pbuf))
            (error "per-expert-sliced-driver-finalize!: certification or PSO/buf init failed"
                   (per-expert-sliced-certificate-reason cert) p-gu p-dn p-gu8 p-dn8 pbuf))
          ;; Pre-populate static `B = 1` identity prefix `pairs[0..15] = [0..15]` ONCE!
          (let ((pu (per-expert-sliced-driver-tmp-pairs-u32 drv)))
            (do ((k 0 (fx+ k 1))) ((fx>= k 16)) (u32vector-set! pu k k))
            (gpu-prog-write-u32! prog pbuf 0 pu 16))
          (set! (per-expert-sliced-driver-layers drv) ord)
          (set! (per-expert-sliced-driver-cache drv) cache)
          (set! (per-expert-sliced-driver-pso-gu drv) p-gu)
          (set! (per-expert-sliced-driver-pso-dn drv) p-dn)
          (set! (per-expert-sliced-driver-pso-gu8 drv) p-gu8)
          (set! (per-expert-sliced-driver-pso-dn8 drv) p-dn8)
          (set! (per-expert-sliced-driver-pairs-buf drv) pbuf)
          (graph-tape-set-range-submit-hook!
            tenc
            (lambda (e os oe b p0 lm akb)
              (%sliced-submit-range! drv e os oe b p0 lm akb)))
          (concurrent-table-set! +sliced-drivers-by-prog+ prog drv)
          #t)))))

(def (per-expert-sliced-driver-for-prog prog)
  (concurrent-table-ref +sliced-drivers-by-prog+ prog #f))

(def (per-expert-sliced-driver-close! drv) => :void
  (when (and (per-expert-sliced-driver? drv) (not (per-expert-sliced-driver-closed? drv)))
    (set! (per-expert-sliced-driver-closed? drv) #t)
    (let ((prog  (per-expert-sliced-driver-prog drv))
          (tenc  (per-expert-sliced-driver-tenc drv))
          (cache (per-expert-sliced-driver-cache drv)))
      (when tenc (graph-tape-clear-range-submit-hook! tenc))
      (when prog
        (concurrent-table-delete! +sliced-drivers-by-prog+ prog)
        (gpu-prog-release-tickets! prog)
        (when (per-expert-sliced-cache? cache)
          (for-each
            (lambda (ev)
              (let ((e (:- ev per-expert-slice-entry)))
                (gpu-prog-unbind-weight-slice! prog (per-expert-slice-entry-gu-wid e))
                (gpu-prog-unbind-weight-slice! prog (per-expert-slice-entry-dn-wid e))))
            (per-expert-sliced-cache-drain-all! (:- cache per-expert-sliced-cache))))
        (for-each
          (lambda (wid) (gpu-prog-unbind-weight-slice! prog wid))
          (per-expert-sliced-driver-dense-wids-rev drv))
        (when (fx>= (per-expert-sliced-driver-pairs-buf drv) 0)
          (gpu-prog-free-buf! prog (per-expert-sliced-driver-pairs-buf drv))
          (set! (per-expert-sliced-driver-pairs-buf drv) -1)))))
  (void))

(def (per-expert-sliced-driver-stats drv) => :list
  (if (not (per-expert-sliced-driver? drv))
    '()
    (let ((cache (per-expert-sliced-driver-cache drv)))
      (append
        (if (per-expert-sliced-cache? cache)
          (per-expert-sliced-cache-stats (:- cache per-expert-sliced-cache))
          '())
        (list (cons 'dense-bytes  (per-expert-sliced-driver-dense-bytes drv))
              (cons 'b1-waves     (per-expert-sliced-driver-b1-waves drv))
              (cons 'batch-waves  (per-expert-sliced-driver-batch-waves drv))
              (cons 'micro-waves  (per-expert-sliced-driver-micro-waves drv))
              (cons 'closed?      (per-expert-sliced-driver-closed? drv)))))))
