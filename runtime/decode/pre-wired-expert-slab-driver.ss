;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Laws 32 & 33: Zero-Copy Dual-Regime Expert-Slab Pool,
;;; Right-Aligned Hot-Last Prefill, Batched 8-Slice Metal 3 Driver &
;;; Cache-Aware Holographic Co-Routing (`runtime/decode/pre-wired-expert-slab-driver.ss`).
;;;
;;; Unifies Law 31/32 zero-copy residency (`PW-1a..1e`: `C_cap = 28`, `0 B` dup RAM,
;;; `8slice`/`8slice_batch` kernels) with Law 33 (`HR-1a..1e`: zero-weight co-router
;;; elimination + continuous `InformationCertificate.` Resident-First cold-miss pruning).
;;; Strict boundaries: ZERO C/FFI imports, ZERO model-name hardcodes, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 host-uma-probe-gguf-weight-profile
                 host-uma-weight-profile-active-working-set-mib)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 coerce-information-certificate cert-moe-corouting-alpha-q16 cert-residency-mass-floor-q16)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        (only-in "per-expert-sliced-driver.ss"
                 +lazy-expert-wid-base+
                 current-per-expert-sliced-moe-mode
                 current-per-expert-sliced-cap-per-layer
                 gguf-header-requests-per-expert-sliced?
                 gguf-store-supports-per-expert-sliced?))

(export
  gguf-header-requests-pre-wired-pool?
  (struct-out pre-wired-slab-layer)
  (struct-out pre-wired-expert-slab-driver)
  pre-wired-expert-slab-driver-create
  pre-wired-expert-slab-driver-bind-hook
  pre-wired-expert-slab-driver-finalize!
  pre-wired-expert-slab-driver-for-prog
  pre-wired-expert-slab-driver-set-certificate!
  pre-wired-expert-slab-driver-set-mass-floor-q16!
  pre-wired-expert-slab-driver-mass-floor-q16
  pre-wired-expert-slab-driver-close!
  pre-wired-expert-slab-driver-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +ggml-type-q4-0+   2)
(def +slot-absent-u32+  65535)
(def +pool-drivers-by-prog+ (make-concurrent-table 16 eq? eq?-hash))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%align-up (x : :fixnum) (a : :fixnum)) => :fixnum
  (if (fx<= a 0) x (fx* (fxquotient (fx+ x (fx- a 1)) a) a)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))

(def (gguf-header-requests-pre-wired-pool? (gguf-path : :string)) => :boolean
  (let ((mode (current-per-expert-sliced-moe-mode)))
    (and (not (or (not mode) (eq? mode 'off) (eq? mode 'sliced) (eq? mode 'law31)))
         (gguf-header-requests-per-expert-sliced? gguf-path))))

(defstruct pre-wired-slab-layer
  ((layer-idx    : :fixnum)
   (router-op    : :fixnum)
   (router-end   : :fixnum)
   (dense-lo     : :fixnum)
   (dense-hi     : :fixnum)
   (moe-gu-op    : :fixnum)
   (moe-dn-op    : :fixnum)
   (merge-lo     : :fixnum)
   (b-hm         : :fixnum)
   (b-top-ids    : :fixnum)
   (b-top-w      : :fixnum)
   (b-moe-act    : :fixnum)
   (b-ym         : :fixnum)
   (H            : :fixnum)
   (ff-e         : :fixnum)
   (n-experts    : :fixnum)
   (top-k        : :fixnum)
   (act-kind     : :fixnum)
   (gu-path      : :string)
   (gu-base-off  : :integer)
   (gu-stride    : :integer)
   (dn-path      : :string)
   (dn-base-off  : :integer)
   (dn-stride    : :integer)
   ;; Per-slot zero-copy `bit 62` weight handles (`-1` = unbound)
   (slot-gu-wids : :s32vector)
   (slot-dn-wids : :s32vector))
  transparent: #t
  final: #t)

(defstruct pre-wired-expert-slab-driver
  (prog
   store
   tenc
   (gguf-path       : :string)
   (lazy-rev        : :list)
   (lazy-vec        : :vector)
   (dense-wids-rev  : :list)
   (dense-bytes     : :integer)
   (unsupported?    : :boolean)
   (layers          : :vector)
   (pool            : :t)
   (pso-gu8         : :fixnum)
   (pso-dn8         : :fixnum)
   (pso-gu8b        : :fixnum)
   (pso-dn8b        : :fixnum)
   (bk-slot-buf     : :fixnum)
   (bk-slot-cap-u32 : :fixnum)
   (tmp-ids-u32     : :u32vector)
   (tmp-bks-u32     : :u32vector)
   (work-tape-u8    : :u8vector)
   (work-tape-cap   : :fixnum)
   (wave-epoch      : :fixnum)
   (b1-waves        : :fixnum)
   (batch-waves     : :fixnum)
   (micro-waves     : :fixnum)
   (slice-binds     : :fixnum)
   (slice-unbinds   : :fixnum)
   (closed?         : :boolean)
   ;; Law 33 (`HR-1a..1e`) Cache-Aware Holographic Co-Routing state & telemetry (tail fields for ABI)
   (cert-kind          : :symbol)
   (cert-alpha-q16     : :fixnum)
   (res-mass-floor-q16 : :fixnum)
   (tmp-ws-f32         : :f32vector)
   (tmp-out-f32        : :f32vector)
   (hr-zero-w-skipped  : :fixnum)
   (hr-cold-dropped    : :fixnum)
   (hr-rows-pruned     : :fixnum)
   (hr-rows-exact      : :fixnum)
   (hr-renorm-writes   : :fixnum))
  transparent: #t)

(def (pre-wired-expert-slab-driver-create prog store (gguf-path : :string := "")) => pre-wired-expert-slab-driver
  (make-pre-wired-expert-slab-driver
    prog store #f gguf-path '() (make-vector 0 #f) '() 0 #f (make-vector 0 #f) #f
    -1 -1 -1 -1 -1 0 (make-u32vector 512 0) (make-u32vector 1024 +slot-absent-u32+)
    (make-u8vector (* 128 +dev-disp-bytes+) 0) 128 0 0 0 0 0 0 #f
    'zero-ulp-exact 0 +hr-q16-one+ (make-f32vector 512 0.0) (make-f32vector 8 0.0) 0 0 0 0 0))

(def (pre-wired-expert-slab-driver-set-certificate! (drv : pre-wired-expert-slab-driver) cert) => :fixnum
  (let* ((c  (coerce-information-certificate cert))
         (aq (cert-moe-corouting-alpha-q16 c))
         (fl (cert-residency-mass-floor-q16 c)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (.@ c kind))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) aq)
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) fl)
    fl))

(def (pre-wired-expert-slab-driver-set-mass-floor-q16! (drv : pre-wired-expert-slab-driver) (floor-q16 : :fixnum)) => :fixnum
  (let ((cl (hr-clamp-floor-q16 floor-q16)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (if (fx>= cl +hr-q16-one+) 'zero-ulp-exact 'custom-q16))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (if (fx>= cl +hr-q16-one+) 0 16076))
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cl)
    cl))

(def (%hr-record-stats! (drv : pre-wired-expert-slab-driver)
                        (zw : :fixnum) (cd : :fixnum) (rp : :fixnum) (re : :fixnum)) => :void
  (set! (pre-wired-expert-slab-driver-hr-zero-w-skipped drv)
    (fx+ (pre-wired-expert-slab-driver-hr-zero-w-skipped drv) zw))
  (set! (pre-wired-expert-slab-driver-hr-cold-dropped drv)
    (fx+ (pre-wired-expert-slab-driver-hr-cold-dropped drv) cd))
  (set! (pre-wired-expert-slab-driver-hr-rows-pruned drv)
    (fx+ (pre-wired-expert-slab-driver-hr-rows-pruned drv) rp))
  (set! (pre-wired-expert-slab-driver-hr-rows-exact drv)
    (fx+ (pre-wired-expert-slab-driver-hr-rows-exact drv) re))
  (void))

(def (pre-wired-expert-slab-driver-mass-floor-q16 (drv : pre-wired-expert-slab-driver)) => :fixnum
  (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))

;; Pure-Scheme `current-gpu-prog-bind-weight-hook`:
;;   - Dense tensors -> dedicated exact-span `bit 62` zero-copy slice (`wholeFileChunksBound = 0`).
;;   - MoE `_exps` tensors -> lazy metadata entry (`monolithicExpsBound = 0`, ZERO Metal call!).
(def (pre-wired-expert-slab-driver-bind-hook (drv : pre-wired-expert-slab-driver))
  (lambda (prog tensor-name)
    (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
      (cond
        ((or (not path) (<= nb 0)) -1)
        ((or (%str-suffix? tensor-name "ffn_gate_up_exps.weight")
             (%str-suffix? tensor-name "ffn_down_exps.weight"))
         (unless (fx= gt +ggml-type-q4-0+)
           (set! (pre-wired-expert-slab-driver-unsupported? drv) #t))
         (let* ((idx (length (pre-wired-expert-slab-driver-lazy-rev drv)))
                (rec (vector tensor-name path off gt nb)))
           (set! (pre-wired-expert-slab-driver-lazy-rev drv)
             (cons rec (pre-wired-expert-slab-driver-lazy-rev drv)))
           (fx+ +lazy-expert-wid-base+ idx)))
        (else
         (let ((wid (gpu-prog-bind-file-slice! prog path off nb)))
           (when (fx>= wid 0)
             (gpu-prog-record-weight-dtype! prog wid gt)
             (set! (pre-wired-expert-slab-driver-dense-wids-rev drv)
               (cons wid (pre-wired-expert-slab-driver-dense-wids-rev drv)))
             (set! (pre-wired-expert-slab-driver-dense-bytes drv)
               (+ (pre-wired-expert-slab-driver-dense-bytes drv) nb)))
           wid))))))

(def (%ensure-work-tape! (drv : pre-wired-expert-slab-driver) (need-recs : :fixnum)) => :u8vector
  (if (fx<= need-recs (pre-wired-expert-slab-driver-work-tape-cap drv))
    (pre-wired-expert-slab-driver-work-tape-u8 drv)
    (let* ((nc (let lp ((c (fxmax 64 (pre-wired-expert-slab-driver-work-tape-cap drv))))
                 (if (fx>= c need-recs) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (pre-wired-expert-slab-driver-work-tape-u8 drv) nt)
      (set! (pre-wired-expert-slab-driver-work-tape-cap drv) nc)
      nt)))

(def (%ensure-bk-slot-buf! (drv : pre-wired-expert-slab-driver) (need-u32 : :fixnum)) => :void
  (when (fx> need-u32 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (old  (pre-wired-expert-slab-driver-bk-slot-buf drv))
           (nc   (let lp ((c (fxmax 4096 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))))
                   (if (fx>= c need-u32) c (lp (fx* c 2)))))
           (nb   (gpu-prog-alloc-raw-buf! prog (fx* nc 4) 0)))
      (when (fx< nb 0) (error "pre-wired-expert-slab-driver: bk-slot-buf alloc failed" nc))
      (when (fx>= old 0) (gpu-prog-free-buf! prog old))
      (set! (pre-wired-expert-slab-driver-bk-slot-buf drv) nb)
      (set! (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv) nc)
      (when (fx> nc (u32vector-length (pre-wired-expert-slab-driver-tmp-bks-u32 drv)))
        (set! (pre-wired-expert-slab-driver-tmp-bks-u32 drv) (make-u32vector nc +slot-absent-u32+))))))

(def (%lookup-lazy-tensor (drv : pre-wired-expert-slab-driver) (wid : :fixnum))
  (let* ((v   (pre-wired-expert-slab-driver-lazy-vec drv))
         (idx (fx- wid +lazy-expert-wid-base+)))
    (and (fx>= idx 0) (fx< idx (vector-length v)) (vector-ref v idx))))

;; Plan wave via Dual-Regime Hot-Core/Probation (`PW-1c`/`PW-1d`) and zero-copy
;; bind ONLY cold misses (`0 B` duplicate anonymous RAM!), retiring displaced slots
;; via epoch-quiesced `bit 61` unbind!
(def (%materialize-layer-dual-regime!
       (drv : pre-wired-expert-slab-driver)
       (lay : pre-wired-slab-layer)
       (experts : :list)
       (wave-ep : :fixnum)
       (prefill-freqs : :t := #f)) => :void
  (let ((prog (pre-wired-expert-slab-driver-prog drv))
        (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
        (li   (pre-wired-slab-layer-layer-idx lay))
        (gp   (pre-wired-slab-layer-gu-path lay))
        (gb   (pre-wired-slab-layer-gu-base-off lay))
        (gs   (pre-wired-slab-layer-gu-stride lay))
        (dp   (pre-wired-slab-layer-dn-path lay))
        (db   (pre-wired-slab-layer-dn-base-off lay))
        (ds   (pre-wired-slab-layer-dn-stride lay))
        (gwv  (pre-wired-slab-layer-slot-gu-wids lay))
        (dwv  (pre-wired-slab-layer-slot-dn-wids lay)))
    (let-values (((_hits misses)
                  (pre-wired-pool-plan-wave! pool li experts wave-ep prefill-freqs)))
      ;; Retire displaced zero-copy slices first via epoch-quiesced `bit 61` unbind
      (for-each
        (lambda (mp)
          (let* ((slot (cdr mp))
                 (ogw  (s32vector-ref gwv slot))
                 (odw  (s32vector-ref dwv slot)))
            (when (fx>= ogw 0)
              (gpu-prog-unbind-weight-slice! prog ogw)
              (s32vector-set! gwv slot -1)
              (set! (pre-wired-expert-slab-driver-slice-unbinds drv)
                (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
            (when (fx>= odw 0)
              (gpu-prog-unbind-weight-slice! prog odw)
              (s32vector-set! dwv slot -1)
              (set! (pre-wired-expert-slab-driver-slice-unbinds drv)
                (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))))
        misses)
      ;; Bind ONLY cold misses via dedicated exact-span `bit 62` zero-copy slice (`0 B` copy!)
      (for-each
        (lambda (mp)
          (let* ((eid  (car mp))
                 (slot (cdr mp))
                 (gwid (gpu-prog-bind-file-slice! prog gp (+ gb (* eid gs)) gs))
                 (dwid (gpu-prog-bind-file-slice! prog dp (+ db (* eid ds)) ds)))
            (when (or (fx< gwid 0) (fx< dwid 0))
              (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
              (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
              (error "pre-wired-expert-slab-driver: bit-62 zero-copy bind failed" li eid slot gwid dwid))
            (s32vector-set! gwv slot gwid)
            (s32vector-set! dwv slot dwid)
            (set! (pre-wired-expert-slab-driver-slice-binds drv)
              (fx+ (pre-wired-expert-slab-driver-slice-binds drv) 2))))
        misses)))
  (void))

;; Emit `B = 1` fused `CB C_L` (`2` dispatches: `mg_moe_gu_8slice_q4_0` + `mg_moe_down_8slice_q4_0` + tail!)
(def (%submit-layer-b1-dual!
       (drv : pre-wired-expert-slab-driver)
       (enc : graph-tape-encoder)
       (lay : pre-wired-slab-layer)
       (eids-list : :list)
       (tail-end : :fixnum)
       (pos0 : :fixnum)
       (lm? : :boolean)
       (akb : :fixnum)
       (wave-ep : :fixnum)) => :fixnum
  (let* ((prog  (pre-wired-expert-slab-driver-prog drv))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (li    (pre-wired-slab-layer-layer-idx lay))
         (K     (length eids-list))
         (H     (pre-wired-slab-layer-H lay))
         (ff-e  (pre-wired-slab-layer-ff-e lay))
         (act   (pre-wired-slab-layer-act-kind lay))
         (gwv   (pre-wired-slab-layer-slot-gu-wids lay))
         (dwv   (pre-wired-slab-layer-slot-dn-wids lay))
         (h-hm  (%h-dev (pre-wired-slab-layer-b-hm lay)))
         (h-ma  (%h-dev (pre-wired-slab-layer-b-moe-act lay)))
         (h-tw  (%h-dev (pre-wired-slab-layer-b-top-w lay)))
         (h-ym  (%h-dev (pre-wired-slab-layer-b-ym lay)))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4))
         (slots (list->vector
                  (map (lambda (eid) (pre-wired-pool-lookup-slot pool li eid)) eids-list)))
         (gu-w  (lambda (j) (%h-w (s32vector-ref gwv (vector-ref slots (if (fx< j K) j 0))))))
         (dn-w  (lambda (j) (%h-w (s32vector-ref dwv (vector-ref slots (if (fx< j K) j 0)))))))
    (let-values (((tail-u8 tail-nd _sr)
                  (graph-tape-compile-or-patch-range!
                    enc (pre-wired-slab-layer-merge-lo lay) tail-end 1 pos0 lm? akb)))
      (let* ((tot-nd (fx+ 2 tail-nd))
             (tape   (%ensure-work-tape! drv tot-nd)))
        (pack-gpu-dispatch-256b!
          tape 0 +dev-disp-tg+ (pre-wired-expert-slab-driver-pso-gu8 drv) gx-gu K 1 64 1 1
          (list (list 0 (gu-w 0)) (list 1 (gu-w 1)) (list 2 (gu-w 2)) (list 3 (gu-w 3))
                (list 4 (gu-w 4)) (list 5 (gu-w 5)) (list 6 (gu-w 6)) (list 7 (gu-w 7))
                (list 8 h-hm) (list 9 h-ma))
          (list (list 10 H) (list 11 ff-e) (list 12 act)))
        (pack-gpu-dispatch-256b!
          tape 1 +dev-disp-tg+ (pre-wired-expert-slab-driver-pso-dn8 drv) gx-dn 1 1 256 1 1
          (list (list 0 (dn-w 0)) (list 1 (dn-w 1)) (list 2 (dn-w 2)) (list 3 (dn-w 3))
                (list 4 (dn-w 4)) (list 5 (dn-w 5)) (list 6 (dn-w 6)) (list 7 (dn-w 7))
                (list 8 h-ma) (list 9 h-tw) (list 10 h-ym))
          (list (list 11 H) (list 12 ff-e) (list 13 K)))
        (when (fx> tail-nd 0)
          (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                             tape (fx* 2 +dev-disp-bytes+)))
        (pre-wired-pool-mark-wave-submitted! pool li eids-list wave-ep)
        (gpu-prog-submit-tape! prog tape tot-nd 0)))))

;; Split a micro-wave's experts into groups of `<= 8` for `mg_moe_*_8slice_batch_q4_0`!
(def (%chunk-by-8 (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      (reverse acc)
      (let take ((t r) (k 0) (cur '()))
        (if (or (null? t) (fx>= k 8))
          (lp t (cons (reverse cur) acc))
          (take (cdr t) (fx+ k 1) (cons (car t) cur)))))))

;; Emit `B > 1` speculative verification (`B = 4..8`, `nw = 1`!) AND prefill (`B = 8..64`)
;; using ZERO-COPY `8slice_batch` (`11/12` POD buffers, ZERO `memcpy`, ZERO `blit-zero`,
;; ZERO `tk-B` wait, Right-Aligned Frequency-Ascending Hot-Last wave ordering)!
(def (%submit-layer-batch-8slice!
       (drv : pre-wired-expert-slab-driver)
       (enc : graph-tape-encoder)
       (lay : pre-wired-slab-layer)
       (B : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (tail-end : :fixnum)
       (pos0 : :fixnum)
       (lm? : :boolean)
       (akb : :fixnum)) => :fixnum
  (let* ((prog  (pre-wired-expert-slab-driver-prog drv))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (li    (pre-wired-slab-layer-layer-idx lay))
         (E     (pre-wired-slab-layer-n-experts lay))
         (K     (pre-wired-slab-layer-top-k lay))
         (H     (pre-wired-slab-layer-H lay))
         (ff-e  (pre-wired-slab-layer-ff-e lay))
         (act   (pre-wired-slab-layer-act-kind lay))
         (cap   (pre-wired-pool-state-cap-per-layer pool))
         (gwv   (pre-wired-slab-layer-slot-gu-wids lay))
         (dwv   (pre-wired-slab-layer-slot-dn-wids lay))
         (h-hm  (%h-dev (pre-wired-slab-layer-b-hm lay)))
         (h-ma  (%h-dev (pre-wired-slab-layer-b-moe-act lay)))
         (h-tw  (%h-dev (pre-wired-slab-layer-b-top-w lay)))
         (h-ym  (%h-dev (pre-wired-slab-layer-b-ym lay)))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4))
         (cnts  (make-s32vector E 0))
         (tot-p (fx* B K))
         (pstr-u32 (%align-up tot-p 64))) ;; 256-byte aligned per-group stride in `bk-slot-buf`
    (let-values (((zw cd rp re ren?)
                  (hr-prune-batch-resident-first!
                    pool li B K E ids-u32 ws-f32
                    (pre-wired-expert-slab-driver-res-mass-floor-q16 drv)
                    (hr-default-k-min K)
                    (fx> B +hr-max-corouted-batch+))))
      (%hr-record-stats! drv zw cd rp re)
      (when ren?
        (gpu-prog-write-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws-f32 tot-p)
        (set! (pre-wired-expert-slab-driver-hr-renorm-writes drv)
          (fx+ (pre-wired-expert-slab-driver-hr-renorm-writes drv) 1))))
    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
      (let ((eid (u32vector-ref ids-u32 i)))
        (when (and (fx>= eid 0) (fx< eid E))
          (s32vector-set! cnts eid (fx+ (s32vector-ref cnts eid) 1)))))
    (let* ((freq-raw (let lp ((e 0) (acc '()))
                       (if (fx>= e E) acc
                         (let ((c (s32vector-ref cnts e)))
                           (lp (fx+ e 1) (if (fx> c 0) (cons (cons e c) acc) acc))))))
           (freq-al (if (null? freq-raw) '((0 . 1)) freq-raw))
           (waves   (pre-wired-pool-partition-prefill-waves freq-al cap))
           (nw      (length waves))
           (max-grp (%ceil-div cap 8)))
      (%ensure-bk-slot-buf! drv (fx* max-grp pstr-u32))
      (let* ((bk-id  (pre-wired-expert-slab-driver-bk-slot-buf drv))
             (h-bks  (%h-dev bk-id))
             (bks    (pre-wired-expert-slab-driver-tmp-bks-u32 drv))
             (gmap   (make-s32vector E +slot-absent-u32+)))
        (let lp ((ws waves) (wi 0))
          (let* ((w-eids (car ws))
                 (last?  (fx= (fx+ wi 1) nw))
                 (ep     (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1)))
            (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
            (set! (pre-wired-expert-slab-driver-micro-waves drv)
              (fx+ (pre-wired-expert-slab-driver-micro-waves drv) 1))
            ;; Materialize wave via Dual-Regime Hot-Core/Probation (`last?` primes Hot Core freqs!)
            (%materialize-layer-dual-regime! drv lay w-eids ep (and last? freq-al))
            (let* ((groups  (%chunk-by-8 w-eids))
                   (ng      (length groups))
                   (moe-nd  (fx* 2 ng)))
              ;; Build disjoint `bk_slots` table for all `ng` 8-expert groups in ONE upload!
              (let glp ((gs groups) (gi 0))
                (when (pair? gs)
                  (let ((g-eids (car gs))
                        (base   (fx* gi pstr-u32)))
                    (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! gmap e +slot-absent-u32+))
                    (let slp ((es g-eids) (k 0))
                      (when (pair? es)
                        (s32vector-set! gmap (car es) k)
                        (slp (cdr es) (fx+ k 1))))
                    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
                      (let ((eid (u32vector-ref ids-u32 i)))
                        (u32vector-set! bks (fx+ base i)
                          (if (and (fx>= eid 0) (fx< eid E))
                            (s32vector-ref gmap eid)
                            +slot-absent-u32+))))
                    (glp (cdr gs) (fx+ gi 1)))))
              (gpu-prog-write-u32! prog bk-id 0 bks (fx* ng pstr-u32))
              (let-values (((tail-u8 tail-nd _sr)
                            (if last?
                              (graph-tape-compile-or-patch-range!
                                enc (pre-wired-slab-layer-merge-lo lay) tail-end B pos0 lm? akb)
                              (values #f 0 0))))
                (let* ((tot-nd (fx+ moe-nd tail-nd))
                       (tape   (%ensure-work-tape! drv tot-nd)))
                  (let elp ((gs groups) (gi 0))
                    (when (pair? gs)
                      (let* ((g-vec (list->vector (car gs)))
                             (gn    (vector-length g-vec))
                             (gu-w  (lambda (j)
                                      (%h-w (s32vector-ref gwv
                                              (pre-wired-pool-lookup-slot
                                                pool li (vector-ref g-vec (if (fx< j gn) j 0)))))))
                             (dn-w  (lambda (j)
                                      (%h-w (s32vector-ref dwv
                                              (pre-wired-pool-lookup-slot
                                                pool li (vector-ref g-vec (if (fx< j gn) j 0)))))))
                             (boff  (fx* gi pstr-u32 4))
                             (aflag (if (and (fx= wi 0) (fx= gi 0)) 0 1))
                             (ri    (fx* gi 2)))
                        (pack-gpu-dispatch-256b!
                          tape ri +dev-disp-tg+ (pre-wired-expert-slab-driver-pso-gu8b drv)
                          gx-gu tot-p 1 64 1 1
                          (list (list 0 (gu-w 0)) (list 1 (gu-w 1)) (list 2 (gu-w 2)) (list 3 (gu-w 3))
                                (list 4 (gu-w 4)) (list 5 (gu-w 5)) (list 6 (gu-w 6)) (list 7 (gu-w 7))
                                (list 8 h-hm) (list 9 h-ma) (list 10 h-bks boff))
                          (list (list 11 H) (list 12 ff-e) (list 13 K) (list 14 act)))
                        (pack-gpu-dispatch-256b!
                          tape (fx+ ri 1) +dev-disp-tg+ (pre-wired-expert-slab-driver-pso-dn8b drv)
                          gx-dn B 1 256 1 1
                          (list (list 0 (dn-w 0)) (list 1 (dn-w 1)) (list 2 (dn-w 2)) (list 3 (dn-w 3))
                                (list 4 (dn-w 4)) (list 5 (dn-w 5)) (list 6 (dn-w 6)) (list 7 (dn-w 7))
                                (list 8 h-ma) (list 9 h-tw) (list 10 h-ym) (list 11 h-bks boff))
                          (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 aflag)))
                        (elp (cdr gs) (fx+ gi 1)))))
                  (when (and last? (fx> tail-nd 0))
                    (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                                       tape (fx* moe-nd +dev-disp-bytes+)))
                  (pre-wired-pool-mark-wave-submitted! pool li w-eids ep)
                  (let ((tk (gpu-prog-submit-tape! prog tape tot-nd 0)))
                    (if last?
                      tk
                      (begin
                        (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                        (pre-wired-pool-complete-epoch! pool ep)
                        (lp (cdr ws) (fx+ wi 1))))))))))))))

;; Master overlapped executor (`A_L -> B_L (GPU Dense FFN) || wait(A_L) -> C_L`):
;; Defers reaping `tk-B` for BOTH `B = 1` AND `B > 1` (zero wasted Dense-FFN waits!).
(def (%pool-submit-range!
       (drv : pre-wired-expert-slab-driver)
       (enc : graph-tape-encoder)
       (op-start : :fixnum)
       (op-end : :fixnum)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lmhead : :fixnum)
       (akb : :fixnum)) => :fixnum
  (let* ((lays (pre-wired-expert-slab-driver-layers drv))
         (nl   (vector-length lays))
         (lm?  (not (fx= run-lmhead 0))))
    (let ((in-lays
            (let lp ((i 0) (acc '()))
              (if (fx>= i nl) (reverse acc)
                (let ((ly (:- (vector-ref lays i) pre-wired-slab-layer)))
                  (if (and (fx>= (pre-wired-slab-layer-router-op ly) op-start)
                           (fx< (pre-wired-slab-layer-moe-dn-op ly) op-end))
                    (lp (fx+ i 1) (cons ly acc))
                    (lp (fx+ i 1) acc)))))))
      (if (null? in-lays)
        (graph-tape-submit-range-raw! enc op-start op-end B pos0 run-lmhead akb)
        (let* ((prog (pre-wired-expert-slab-driver-prog drv))
               (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (lvec (list->vector in-lays))
               (m    (vector-length lvec))
               (lay0 (:- (vector-ref lvec 0) pre-wired-slab-layer))
               (tk-A (graph-tape-submit-range-raw!
                       enc op-start (pre-wired-slab-layer-router-end lay0) B pos0 0 akb)))
          (if (fx= B 1)
            (set! (pre-wired-expert-slab-driver-b1-waves drv)
              (fx+ (pre-wired-expert-slab-driver-b1-waves drv) 1))
            (set! (pre-wired-expert-slab-driver-batch-waves drv)
              (fx+ (pre-wired-expert-slab-driver-batch-waves drv) 1)))
          (let lp ((idx 0) (cur-A tk-A) (prev-B -1))
            (if (or (fx< cur-A 0) (fx>= idx m))
              (begin
                (when (and (fx>= prev-B 0) (fx>= cur-A 0)) (gpu-prog-wait-ticket! prog prev-B))
                cur-A)
              (let* ((lay   (:- (vector-ref lvec idx) pre-wired-slab-layer))
                     (d-lo  (pre-wired-slab-layer-dense-lo lay))
                     (d-hi  (pre-wired-slab-layer-dense-hi lay))
                     (last? (fx= (fx+ idx 1) m))
                     (tail-end (if last? op-end
                                 (pre-wired-slab-layer-router-end
                                   (:- (vector-ref lvec (fx+ idx 1)) pre-wired-slab-layer))))
                     (tk-B  (if (fx< d-lo d-hi)
                              (graph-tape-submit-range-raw! enc d-lo d-hi B pos0 0 akb)
                              -1))
                     (wrc   (gpu-prog-wait-ticket! prog cur-A)))
                (when (fx>= prev-B 0) (gpu-prog-wait-ticket! prog prev-B))
                (if (not (fx= wrc 0))
                  (begin (when (fx>= tk-B 0) (gpu-prog-wait-ticket! prog tk-B)) -1)
                  (let* ((K    (pre-wired-slab-layer-top-k lay))
                         (need (fx* B K))
                         (ids  (if (fx<= need (u32vector-length (pre-wired-expert-slab-driver-tmp-ids-u32 drv)))
                                 (pre-wired-expert-slab-driver-tmp-ids-u32 drv)
                                 (let ((nv (make-u32vector need 0)))
                                   (set! (pre-wired-expert-slab-driver-tmp-ids-u32 drv) nv) nv)))
                         (ws   (if (fx<= need (f32vector-length (pre-wired-expert-slab-driver-tmp-ws-f32 drv)))
                                 (pre-wired-expert-slab-driver-tmp-ws-f32 drv)
                                 (let ((nw (make-f32vector need 0.0)))
                                   (set! (pre-wired-expert-slab-driver-tmp-ws-f32 drv) nw) nw))))
                    (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
                    (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
                    (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
                    (if (fx= B 1)
                      (let* ((ep   (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
                             (li   (pre-wired-slab-layer-layer-idx lay))
                             (eids (let elp ((k 0) (a '())) (if (fx>= k K) (reverse a) (elp (fx+ k 1) (cons (u32vector-ref ids k) a)))))
                             (wlst (let wlp ((k 0) (a '())) (if (fx>= k K) (reverse a) (wlp (fx+ k 1) (cons (f32vector-ref ws k) a))))))
                        (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
                        (let-values (((ke kw zw cd ren?)
                                      (hr-prune-row-resident-first
                                        pool li eids wlst
                                        (hr-b1-mass-floor-q16
                                          (pre-wired-expert-slab-driver-cert-alpha-q16 drv)
                                          (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
                                        (hr-default-k-min K))))
                          (%hr-record-stats! drv zw cd (if (fx> cd 0) 1 0) (if (fx> cd 0) 0 1))
                          (let* ((deg? (null? ke))
                                 (fe   (if deg? (list (car eids)) ke))
                                 (fw   (if deg? '(0.0) kw))
                                 (fn   (length fe)))
                            (when (or ren? deg?)
                              (let ((ov (pre-wired-expert-slab-driver-tmp-out-f32 drv)))
                                (let cp ((r fw) (k 0))
                                  (when (pair? r) (f32vector-set! ov k (car r)) (cp (cdr r) (fx+ k 1))))
                                (gpu-prog-write-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ov fn)
                                (set! (pre-wired-expert-slab-driver-hr-renorm-writes drv)
                                  (fx+ (pre-wired-expert-slab-driver-hr-renorm-writes drv) 1))))
                            (%materialize-layer-dual-regime! drv lay fe ep #f)
                            (let ((tk-C (%submit-layer-b1-dual!
                                          drv enc lay fe tail-end pos0 (and last? lm?) akb ep)))
                              (lp (fx+ idx 1) tk-C tk-B)))))
                      (let ((tk-C (%submit-layer-batch-8slice!
                                    drv enc lay B ids ws tail-end pos0 (and last? lm?) akb)))
                        (lp (fx+ idx 1) tk-C tk-B)))))))))))))

;; Finalize Law 32 Zero-Copy Dual-Regime Driver (`PW-1a..1e`):
;;   - Adaptive UM-2a-bounded per-layer cap (`C_cap = 28..30`, `0 B` anonymous expert RAM!)
;;   - `8slice` (`B=1`) + `8slice_batch` (`B>1`) zero-copy GPU kernels
;;   - Hardware-honest `pre-wired-pool-certify` gate verified fail-closed!
(def (pre-wired-expert-slab-driver-finalize!
       (drv : pre-wired-expert-slab-driver)
       (tenc : graph-tape-encoder)) => :boolean
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (lvec (list->vector (reverse (pre-wired-expert-slab-driver-lazy-rev drv)))))
    (set! (pre-wired-expert-slab-driver-tenc drv) tenc)
    (set! (pre-wired-expert-slab-driver-lazy-vec drv) lvec)
    (when (pre-wired-expert-slab-driver-unsupported? drv)
      (error "pre-wired-expert-slab-driver-finalize!: unsupported non-Q4_0 MoE expert tensor"))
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
                      (error "pre-wired-expert-slab-driver-finalize!: monolithic MoE tensor bound"
                             li gu-w0 dn-w0))
                    (when (fx> K 8)
                      (error "pre-wired-expert-slab-driver-finalize!: top-k > 8 unsupported" K))
                    (let* ((gu-nb  (vector-ref gu-lt 4))
                           (dn-nb  (vector-ref dn-lt 4))
                           (gu-st  (quotient gu-nb E))
                           (dn-st  (quotient dn-nb E))
                           (r-end  (if (and (fx< (fx+ i 1) gu-op)
                                            (begin (gpu-prog-read-op prog (fx+ i 1) meta)
                                                   (and (fx= (u32vector-ref meta 0) +mg-op-rmsnorm+)
                                                        (fx= (u32vector-ref meta 2) b-hm))))
                                     (fx+ i 2) (fx+ i 1))))
                      (set! found
                        (cons (make-pre-wired-slab-layer
                                li i r-end r-end gu-op gu-op dn-op (fx+ dn-op 1)
                                b-hm b-ids b-w b-ma b-ym H ff-e E K act
                                (vector-ref gu-lt 1) (vector-ref gu-lt 2) gu-st
                                (vector-ref dn-lt 1) (vector-ref dn-lt 2) dn-st
                                (make-s32vector 0 -1) (make-s32vector 0 -1))
                              found))
                      (set! li (fx+ li 1))))))
              (lp (if (fx>= dn-op 0) (fx+ dn-op 1) (fx+ i 1))))
            (lp (fx+ i 1)))))
      (let* ((ord  (list->vector (reverse found)))
             (nl   (vector-length ord)))
        (when (fx<= nl 0)
          (error "pre-wired-expert-slab-driver-finalize!: zero Sparse-MoE layers discovered"))
        (let* ((lay0   (:- (vector-ref ord 0) pre-wired-slab-layer))
               (E      (pre-wired-slab-layer-n-experts lay0))
               (K      (pre-wired-slab-layer-top-k lay0))
               (sbyte  (+ (pre-wired-slab-layer-gu-stride lay0)
                          (pre-wired-slab-layer-dn-stride lay0)))
               (dmib   (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576))
               (dkvmib (fx+ dmib 450))
               (gpath  (let ((gp (pre-wired-expert-slab-driver-gguf-path drv)))
                         (if (fx> (string-length gp) 0) gp (pre-wired-slab-layer-gu-path lay0))))
               (wprof  (host-uma-probe-gguf-weight-profile
                         gpath 640 read-only-mmap?: #t per-expert-sliced-gpu?: #t))
               (budget (fxmax (fx+ dkvmib (fx+ 1 (:- (pre-wired-pool-ceil-mib (* nl K sbyte)) :fixnum)))
                              (host-uma-weight-profile-active-working-set-mib wprof)))
               (pool   (create-pre-wired-pool-state
                         nl E K
                         slice-bytes:           sbyte
                         dense-and-kv-mib:      dkvmib
                         um2a-wired-budget-mib: budget
                         cap-per-layer:         (current-per-expert-sliced-cap-per-layer)))
               (cap    (pre-wired-pool-state-cap-per-layer pool))
               (p-gu8  (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_8slice_q4_0" -1 0 0 0 0))
               (p-dn8  (gpu-prog-resolve-pso! prog 1 "mg_moe_down_8slice_q4_0" -1 0 0 0 0))
               (p-gu8b (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_8slice_batch_q4_0" -1 0 0 0 0))
               (p-dn8b (gpu-prog-resolve-pso! prog 1 "mg_moe_down_8slice_batch_q4_0" -1 0 0 0 0)))
          (when (or (fx<= cap 0) (fx< p-gu8 0) (fx< p-dn8 0) (fx< p-gu8b 0) (fx< p-dn8b 0))
            (error "pre-wired-expert-slab-driver-finalize!: cap/PSO init failed"
                   cap p-gu8 p-dn8 p-gu8b p-dn8b))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let ((lay (:- (vector-ref ord l) pre-wired-slab-layer)))
              (set! (pre-wired-slab-layer-slot-gu-wids lay) (make-s32vector cap -1))
              (set! (pre-wired-slab-layer-slot-dn-wids lay) (make-s32vector cap -1))))
          (pre-wired-pool-activate-pools! pool)
          (let ((cert (pre-wired-pool-certify pool)))
            (unless (pre-wired-pool-certificate-certified? cert)
              (error "pre-wired-expert-slab-driver-finalize!: Law 32 certification failed"
                     (pre-wired-pool-certificate-reason cert)
                     (pre-wired-pool-certificate-wired-total-mib cert)
                     (pre-wired-pool-certificate-um2a-wired-budget-mib cert))))
          (set! (pre-wired-expert-slab-driver-layers drv) ord)
          (set! (pre-wired-expert-slab-driver-pool drv) pool)
          (set! (pre-wired-expert-slab-driver-pso-gu8 drv) p-gu8)
          (set! (pre-wired-expert-slab-driver-pso-dn8 drv) p-dn8)
          (set! (pre-wired-expert-slab-driver-pso-gu8b drv) p-gu8b)
          (set! (pre-wired-expert-slab-driver-pso-dn8b drv) p-dn8b)
          (%ensure-bk-slot-buf! drv 4096)
          (graph-tape-set-range-submit-hook!
            tenc
            (lambda (e os oe b p0 lm akb)
              (%pool-submit-range! drv e os oe b p0 lm akb)))
          (concurrent-table-set! +pool-drivers-by-prog+ prog drv)
          #t)))))

(def (pre-wired-expert-slab-driver-for-prog prog)
  (concurrent-table-ref +pool-drivers-by-prog+ prog #f))

(def (pre-wired-expert-slab-driver-close! drv) => :void
  (when (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (set! (pre-wired-expert-slab-driver-closed? drv) #t)
    (let ((prog (pre-wired-expert-slab-driver-prog drv))
          (tenc (pre-wired-expert-slab-driver-tenc drv))
          (pool (pre-wired-expert-slab-driver-pool drv))
          (lays (pre-wired-expert-slab-driver-layers drv)))
      (when tenc (graph-tape-clear-range-submit-hook! tenc))
      (when prog
        (concurrent-table-delete! +pool-drivers-by-prog+ prog)
        (gpu-prog-release-tickets! prog)
        (when (pre-wired-pool-state? pool)
          (pre-wired-pool-drain-all! (:- pool pre-wired-pool-state)))
        (do ((l 0 (fx+ l 1))) ((fx>= l (vector-length lays)))
          (let* ((lay (:- (vector-ref lays l) pre-wired-slab-layer))
                 (gwv (pre-wired-slab-layer-slot-gu-wids lay))
                 (dwv (pre-wired-slab-layer-slot-dn-wids lay)))
            (do ((s 0 (fx+ s 1))) ((fx>= s (s32vector-length gwv)))
              (when (fx>= (s32vector-ref gwv s) 0)
                (gpu-prog-unbind-weight-slice! prog (s32vector-ref gwv s))
                (s32vector-set! gwv s -1))
              (when (fx>= (s32vector-ref dwv s) 0)
                (gpu-prog-unbind-weight-slice! prog (s32vector-ref dwv s))
                (s32vector-set! dwv s -1)))))
        (for-each
          (lambda (wid) (gpu-prog-unbind-weight-slice! prog wid))
          (pre-wired-expert-slab-driver-dense-wids-rev drv))
        (when (fx>= (pre-wired-expert-slab-driver-bk-slot-buf drv) 0)
          (gpu-prog-free-buf! prog (pre-wired-expert-slab-driver-bk-slot-buf drv))
          (set! (pre-wired-expert-slab-driver-bk-slot-buf drv) -1)))))
  (void))

(def (pre-wired-expert-slab-driver-stats drv) => :list
  (if (not (pre-wired-expert-slab-driver? drv))
    '()
    (let ((pool (pre-wired-expert-slab-driver-pool drv)))
      (append
        (if (pre-wired-pool-state? pool)
          (pre-wired-pool-stats (:- pool pre-wired-pool-state))
          '())
        (list (cons 'backing-mode         'zero-copy-dual-regime)
              (cons 'anonymous-pool-bytes 0)
              (cons 'dense-bytes          (pre-wired-expert-slab-driver-dense-bytes drv))
              (cons 'b1-waves             (pre-wired-expert-slab-driver-b1-waves drv))
              (cons 'batch-waves          (pre-wired-expert-slab-driver-batch-waves drv))
              (cons 'micro-waves          (pre-wired-expert-slab-driver-micro-waves drv))
              (cons 'slice-binds          (pre-wired-expert-slab-driver-slice-binds drv))
              (cons 'slice-unbinds        (pre-wired-expert-slab-driver-slice-unbinds drv))
              (cons 'cert-kind            (pre-wired-expert-slab-driver-cert-kind drv))
              (cons 'res-mass-floor-q16   (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
              (cons 'hr-zero-w-skipped    (pre-wired-expert-slab-driver-hr-zero-w-skipped drv))
              (cons 'hr-cold-dropped      (pre-wired-expert-slab-driver-hr-cold-dropped drv))
              (cons 'hr-rows-pruned       (pre-wired-expert-slab-driver-hr-rows-pruned drv))
              (cons 'hr-rows-exact        (pre-wired-expert-slab-driver-hr-rows-exact drv))
              (cons 'hr-renorm-writes     (pre-wired-expert-slab-driver-hr-renorm-writes drv))
              (cons 'closed?              (pre-wired-expert-slab-driver-closed? drv)))))))
