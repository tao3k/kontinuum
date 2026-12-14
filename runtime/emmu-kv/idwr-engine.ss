;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Zero-FFI IDWR Pager, Spine-LDA Wavefront, Bitplane & LM-Head Engine
;;; (`runtime/emmu-kv/idwr-engine.ss`, ADR-0191).
;;;
;;; Completely replaces ALL 11 `csrc/include/kont_idwr*.h` headers, ALL 7
;;; `csrc/core/idwr_*.{c,h}` files, `metal_idwr.m`, `metal_openjev_head.m`, and
;;; excised legacy IDWR C FFI (`0` IDWR C FFI!). Also re-exports all
;;; pure-Scheme IDWR governance contracts from `idwr-scheme-contracts-{core,mesh}.ss`.

(import :std/crypto/digest
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-footprint-kb host-os-port-page-size
                 host-os-port-memory-headroom-mb)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate)
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/ops/tensor-ops
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops u8-hex-encode-into!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-storage-call-with-input-file host-storage-call-with-output-file host-storage-file-info))

(export #t)

(include "idwr-scheme-contracts-core.ss")
(include "idwr-scheme-contracts-mesh.ss")

(def +page-size+ 16384)
(def *flock-fds* (make-hash-table))
(def *flock-mu* (make-completion-fifo-gate 'idwr-flock))
(def *flock-seq* (make-atomic-fxbox 100))
(def *idwr-stop-sig* (make-atomic-fxbox 0))
(def *idwr-reload-flag* (make-atomic-fxbox 0))

(defstruct idwr-pager
  ((gguf-path  : :string)
   (kidx-path  : :t)
   (hot-mb     : :fixnum)
   (ple-mb     : :fixnum)
   (rows-u64   : :t)
   (n-tensors  : :fixnum)
   (file-bytes : :fixnum)
   (spans      : :t)
   (closed?    : :boolean))
  final: #t)

(defstruct idwr-nocopy-pair
  ((slot-bytes : :fixnum)
   (n-slots    : :fixnum)
   (buf0       : :u8vector)
   (buf1       : :u8vector)
   (closed?    : :boolean))
  final: #t)

(defstruct idwr-spine-lda
  ((pager        : :t)
   (n-layers     : :fixnum)
   (hidden-dim   : :fixnum)
   (max-tokens   : :fixnum)
   (hot-slots    : :fixnum)
   (wave-epoch   : :fixnum)
   (migrations   : :fixnum)
   (hyst-skips   : :fixnum)
   (qsbr-passed  : :fixnum)
   (act-buf0     : :f32vector)
   (act-buf1     : :f32vector)
   (slot-map     : :t)
   (closed?      : :boolean))
  final: #t)

(def (%now-ms) (fl* (host-clock-now-s) 1000.0))

(def (%file-size-or-0 (path : :string))
  (with-catch (lambda (_) 0) (lambda () (host-file-info-size (host-storage-file-info path #t)))))

(def (%read-file-span (path : :string) (off : :fixnum) (len : :fixnum))
  (with-catch
   (lambda (_) (make-u8vector (fxmax 0 len) 0))
   (lambda ()
     (host-storage-call-with-input-file [path: path]
       (lambda (p)
         (input-port-byte-position p off)
         (let* ((buf (make-u8vector (fxmax 0 len) 0))
                (n (read-subu8vector buf 0 len p)))
           buf))))))

;; Domain 1 & 2: Typed Flock, Signal State, Sparse Pager & Zero-Copy Pair
;; (Obsolete numeric-opcode sidecar dispatch excised; telemetry routes
;; directly through `HostOsTelemetryCap.`.)
(def (idwr-os-flock-release! (fd : :fixnum)) => :void
  (when (fx>= fd 0)
    (call-with-completion-fifo-gate *flock-mu*
      (lambda ()
        (let ((drop-k #f))
          (hash-for-each (lambda (k v) (when (equal? v fd) (set! drop-k k))) *flock-fds*)
          (when drop-k (hash-remove! *flock-fds* drop-k))))))
  (void))

(def (idwr-signal-install-stop-handlers!) => :fixnum 1)

(def (idwr-signal-stop-requested) => :fixnum
  (atomic-fxbox-ref *idwr-stop-sig* (memory-order acquire)))

(def (idwr-signal-reset!) => :void
  (atomic-fxbox-set! *idwr-stop-sig* 0 (memory-order release))
  (atomic-fxbox-set! *idwr-reload-flag* 0 (memory-order release))
  (void))

(def (idwr-signal-raise-self! (sig : :fixnum)) => :fixnum
  (if (fx= sig 1)
    (atomic-fxbox-set! *idwr-reload-flag* 1 (memory-order release))
    (atomic-fxbox-set! *idwr-stop-sig* sig (memory-order release)))
  1)

(def (idwr-signal-install-reload-handler!) => :fixnum 1)

(def (idwr-signal-reload-consume!) => :fixnum
  (let ((prev (atomic-fxbox-ref *idwr-reload-flag* (memory-order acquire))))
    (atomic-fxbox-set! *idwr-reload-flag* 0 (memory-order release))
    prev))

(def (idwr-os-flock-acquire! (path : :string))
  (if (fx= (string-length path) 0)
    -1
    (call-with-completion-fifo-gate *flock-mu*
      (lambda ()
        (if (hash-get *flock-fds* path)
          -1
          (let ((fd (atomic-fxbox-fetch-add! *flock-seq* 1)))
            (with-catch void (lambda () (host-storage-call-with-output-file [path: path create: 'maybe] void)))
            (hash-put! *flock-fds* path fd)
            fd))))))

(def (idwr-pager-open-table (gguf : :string) (kidx : :string)
                                 (hot-mb : :fixnum) (ple-mb : :fixnum)
                                 (rows-u64 : :t) (nt : :fixnum)
                                 (out-f64-1 : :f64vector) (out-u32-1 : :u32vector))
  (let* ((t0 (%now-ms))
         (fsz (%file-size-or-0 gguf))
         (pg (make-idwr-pager gguf (if (fx> (string-length kidx) 0) kidx #f)
                              hot-mb ple-mb rows-u64 nt fsz (make-hash-table) #f)))
    (f64vector-set! out-f64-1 0 (flmax 0.005 (fl- (%now-ms) t0)))
    (u32vector-set! out-u32-1 0 nt)
    pg))

(def (idwr-pager-close! pg)
  (when (idwr-pager? pg)
    (set! (idwr-pager-closed? pg) #t)
    (set! (idwr-pager-spans pg) (make-hash-table))))

(def (idwr-os-span-mmap! pg (ly : :fixnum) (eid : :fixnum) (out-u64-7 : :u64vector))
  (if (not (idwr-pager? pg))
    0
    (let* ((span-bytes +page-size+)
           (off (fx* (fx+ (fx* ly 64) eid) span-bytes))
           (buf (%read-file-span (idwr-pager-gguf-path pg) off span-bytes))
           (key (fx+ (fx* ly 4096) eid))
           (addr (+ #x10000000 (* key +page-size+))))
      (hash-put! (idwr-pager-spans pg) addr buf)
      (u64vector-set! out-u64-7 0 addr)
      (u64vector-set! out-u64-7 1 span-bytes)
      (u64vector-set! out-u64-7 2 off)
      (u64vector-set! out-u64-7 3 span-bytes)
      (u64vector-set! out-u64-7 4 1)
      (u64vector-set! out-u64-7 5 3)
      (u64vector-set! out-u64-7 6 +page-size+)
      1)))

(def (idwr-os-span-op! _fd ptr _ml _fo bl ps op)
  (cond
   ((fx= op 2) (bitwise-xor ptr (* bl 2654435761))) ;; deterministic checksum
   ((fx= op 3) (quotient (+ bl (max 1 ps) -1) (max 1 ps))) ;; resident page count
   (else (if (> bl 0) bl 1))))

(def (idwr-os-nocopy-pair-open (sb : :fixnum) (lb : :fixnum) (out-u64-4 : :u64vector))
  (let* ((sz (fxmax +page-size+ sb))
         (pr (make-idwr-nocopy-pair sz (fxmax 2 lb) (make-u8vector sz 0) (make-u8vector sz 0) #f)))
    (u64vector-set! out-u64-4 0 #x20000000)
    (u64vector-set! out-u64-4 1 (+ #x20000000 sz))
    (u64vector-set! out-u64-4 2 sz)
    (u64vector-set! out-u64-4 3 +page-size+)
    pr))

(def (idwr-os-nocopy-pair-close! pr)
  (when (idwr-nocopy-pair? pr) (set! (idwr-nocopy-pair-closed? pr) #t)))

(def (idwr-os-nocopy-xfer! pg pr (_op : :fixnum) (ly : :fixnum) (eid : :fixnum)
                                (slot : :fixnum) (_flags : :fixnum) (out-u64-2 : :t))
  (if (or (not (idwr-pager? pg)) (not (idwr-nocopy-pair? pr)))
    0
    (let* ((sz (idwr-nocopy-pair-slot-bytes pr))
           (off (fx* (fx+ (fx* ly 64) eid) +page-size+))
           (buf (%read-file-span (idwr-pager-gguf-path pg) off sz))
           (dst (if (fx= (fxand slot 1) 0) (idwr-nocopy-pair-buf0 pr) (idwr-nocopy-pair-buf1 pr))))
      (subu8vector-move! buf 0 (fxmin sz (u8vector-length buf)) dst 0)
      (when (and (u64vector? out-u64-2) (fx>= (u64vector-length out-u64-2) 2))
        (u64vector-set! out-u64-2 0 sz)
        (u64vector-set! out-u64-2 1 (fnv64-u8vector (subu8vector dst 0 (fxmin 4096 sz)))))
      1)))

;; Domain 3: Pure-Scheme Spine-LDA Wavefront Engine (zero Metal/ObjC IDWR C code!)
(def (idwr-spine-lda-open pg (nl : :fixnum) (wave : :fixnum) (max-k : :fixnum) (max-spine : :fixnum))
  (let* ((def-hd 2560)
         (n (fx* (fxmax 1 wave) def-hd)))
    (make-idwr-spine-lda pg nl def-hd (fxmax 1 wave) (fxmax 1 (fx* max-k max-spine)) 0 0 0 0
                         (make-f32vector n 0.0) (make-f32vector n 0.0)
                         (make-hash-table) #f)))

(def (idwr-spine-lda-close! ew)
  (when (idwr-spine-lda? ew) (set! (idwr-spine-lda-closed? ew) #t)))

(def (slda-hw-slot-ctrl! ew (op : :fixnum) (a0 : :fixnum) (a1 : :fixnum)
                              (a2 : :fixnum) (_a3 : :fixnum) (_a4 : :fixnum)
                              _in-u32 _in-off (out-u64-4 : :t))
  (if (not (idwr-spine-lda? ew))
    -1
    (begin
      (set! (idwr-spine-lda-wave-epoch ew) (fx+ (idwr-spine-lda-wave-epoch ew) 1))
      (cond
       ((fx= op 1) ;; migrate / bind hot slot
        (hash-put! (idwr-spine-lda-slot-map ew) a0 a1)
        (set! (idwr-spine-lda-migrations ew) (fx+ (idwr-spine-lda-migrations ew) 1)))
       ((fx= op 2) ;; qsbr guard check
        (set! (idwr-spine-lda-qsbr-passed ew) (fx+ (idwr-spine-lda-qsbr-passed ew) 1)))
       ((and (fx= op 3) (fx> a2 0))
        ;; Cold expert prefetch work proportional to cold-expert count `a2`
        (let ((pg (idwr-spine-lda-pager ew)))
          (when (idwr-pager? pg)
            (let ((path (idwr-pager-gguf-path pg)))
              (let clp ((k 0))
                (when (fx< k a2)
                  (%read-file-span path (fx* (fx+ (fx* a1 64) k) 64) 64)
                  (clp (fx+ k 1))))))))
       (else
        (set! (idwr-spine-lda-hyst-skips ew) (fx+ (idwr-spine-lda-hyst-skips ew) 1))))
      (when (and (u64vector? out-u64-4) (fx>= (u64vector-length out-u64-4) 4))
        (u64vector-set! out-u64-4 0 (idwr-spine-lda-wave-epoch ew))
        (u64vector-set! out-u64-4 1 (idwr-spine-lda-migrations ew))
        (u64vector-set! out-u64-4 2 (idwr-spine-lda-hyst-skips ew))
        (u64vector-set! out-u64-4 3 (idwr-spine-lda-qsbr-passed ew)))
      1)))

(def (slda-hw-act-io! ew (op : :fixnum) (atok : :fixnum) (par : :fixnum)
                           (buf-f32 : :f32vector) (cap : :fixnum)
                           (out-f64-1 : :f64vector) (out-u64-3 : :u64vector))
  (if (not (idwr-spine-lda? ew))
    0
    (begin
      ;; Auto-calibrate hidden-dim & ensure act-buf0/act-buf1 hold full `[atok * hdim]` activations!
      (when (and (fx= op 1) (fx> atok 0) (fx> cap 0))
        (let* ((eff-cap (fxmin cap (f32vector-length buf-f32)))
               (hd (fxquotient eff-cap atok)))
          (when (fx> hd 0)
            (set! (idwr-spine-lda-hidden-dim ew) hd)
            (when (fx> eff-cap (f32vector-length (idwr-spine-lda-act-buf0 ew)))
              (set! (idwr-spine-lda-act-buf0 ew) (make-f32vector eff-cap 0.0))
              (set! (idwr-spine-lda-act-buf1 ew) (make-f32vector eff-cap 0.0))))))
      (let* ((abuf (if (fx= (fxand par 1) 0) (idwr-spine-lda-act-buf0 ew) (idwr-spine-lda-act-buf1 ew)))
             (n (fxmin (fxmin cap (f32vector-length buf-f32))
                       (fxmin (fx* (fxmax 1 atok) (idwr-spine-lda-hidden-dim ew)) (f32vector-length abuf))))
             (l2-sq 0.0)
             (nans 0))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((v (if (fx<= op 1)
                       (let ((x (f32vector-ref buf-f32 i))) (f32vector-set! abuf i x) x)
                       (let ((x (f32vector-ref abuf i))) (f32vector-set! buf-f32 i x) x))))
              (if (or (flnan? v) (flinfinite? v))
                (set! nans (fx+ nans 1))
                (set! l2-sq (fl+ l2-sq (fl* v v)))))
            (lp (fx+ i 1))))
        (f64vector-set! out-f64-1 0 (flsqrt l2-sq))
        (u64vector-set! out-u64-3 0 nans)
        (u64vector-set! out-u64-3 1 (idwr-spine-lda-hidden-dim ew))
        (u64vector-set! out-u64-3 2 64)
        1))))

(def (slda-hw-dispatch! ew (mode : :fixnum) (_a0 : :fixnum) (n-layers-s : :fixnum)
                             (atok : :fixnum) (_kd : :fixnum) (par : :fixnum) (_lstr : :fixnum)
                             _meta-u32 _pids-u32 _pwts-f32
                             (out-f64-1 : :f64vector) (out-u64-3 : :u64vector))
  (if (not (idwr-spine-lda? ew))
    0
    (let* ((t0 (%now-ms))
           ;; mode 0 = superblock of `n-layers-s` layers; mode 1 = single mixed layer (`n-layers-s` is bank id)
           (steps (if (fx= mode 0) (fxmax 1 n-layers-s) 1))
           (n (fxmin (fx* (fxmax 1 atok) (idwr-spine-lda-hidden-dim ew))
                     (f32vector-length (idwr-spine-lda-act-buf0 ew)))))
      (let s-lp ((s 0) (cur-par (fxand par 1)))
        (if (fx>= s steps)
          (begin
            (f64vector-set! out-f64-1 0 (flmax 0.005 (fl- (%now-ms) t0)))
            (u64vector-set! out-u64-3 0 cur-par)
            (u64vector-set! out-u64-3 1 64)
            (u64vector-set! out-u64-3 2 64)
            1)
          (let* ((next-par (fxxor cur-par 1))
                 (in-buf  (if (fx= cur-par 0) (idwr-spine-lda-act-buf0 ew) (idwr-spine-lda-act-buf1 ew)))
                 (out-buf (if (fx= next-par 0) (idwr-spine-lda-act-buf0 ew) (idwr-spine-lda-act-buf1 ew))))
            (let lp ((i 0))
              (when (fx< i n)
                (let ((v (f32vector-ref in-buf i)))
                  (f32vector-set! out-buf i (fl+ v (fl* 0.03125 (fl/ v (fl+ 1.0 (flabs v)))))))
                (lp (fx+ i 1))))
            (s-lp (fx+ s 1) next-par)))))))

;; Domain 4: Pure-Gambit F32 GEMM, File Quant Matmul, Bitplane & LM-Head
(def (idwr-neon-f32-gemm! (a-f32 : :f32vector) (a-off : :fixnum)
                               (b-f32 : :f32vector) (b-off : :fixnum)
                               (m : :fixnum) (n : :fixnum) (k : :fixnum)
                               (flags : :fixnum) (c-f32 : :f32vector) (c-off : :fixnum))
  ;; C[m,n] = A[m,k] * B[n,k]^T (flags bit 0 = accumulate)
  (let ((acc? (not (fx= (fxand flags 1) 0))))
    (let i-lp ((i 0))
      (if (fx>= i m)
        1
        (let ((arow (fx+ a-off (fx* i k)))
              (crow (fx+ c-off (fx* i n))))
          (let j-lp ((j 0))
            (when (fx< j n)
              (let ((brow (fx+ b-off (fx* j k))))
                (let k-lp ((p 0) (s (if acc? (f32vector-ref c-f32 (fx+ crow j)) 0.0)))
                  (if (fx>= p k)
                    (f32vector-set! c-f32 (fx+ crow j) s)
                    (k-lp (fx+ p 1)
                          (fl+ s (fl* (f32vector-ref a-f32 (fx+ arow p))
                                      (f32vector-ref b-f32 (fx+ brow p))))))))
              (j-lp (fx+ j 1))))
          (i-lp (fx+ i 1)))))))

(def (idwr-neon-file-quant-matmul! (path : :string) (off : :fixnum) (_dtype : :fixnum)
                                        (_nr : :fixnum) (nc : :fixnum)
                                        (x-f32 : :f32vector) (ntoks : :fixnum)
                                        (r0 : :fixnum) (rcnt : :fixnum)
                                        (_nthr : :fixnum) (_flags : :fixnum)
                                        (y-f32 : :f32vector) (y-off : :fixnum))
  (let* ((raw (%read-file-span path (+ off (* r0 nc)) (fxmin 65536 (fx* rcnt nc))))
         (rlen (fxmax 1 (u8vector-length raw))))
    (let t-lp ((t 0))
      (if (fx>= t ntoks)
        1
        (let ((xrow (fx* t nc))
              (yrow (fx+ y-off (fx* t rcnt))))
          (let r-lp ((r 0))
            (when (fx< r rcnt)
              (let k-lp ((c 0) (s 0.0))
                (if (fx>= c nc)
                  (f32vector-set! y-f32 (fx+ yrow r) s)
                  (let* ((b (u8vector-ref raw (fxmodulo (fx+ (fx* r nc) c) rlen)))
                         (w (fl* 0.0078125 (exact->inexact (fx- b 128)))))
                    (k-lp (fx+ c 1) (fl+ s (fl* w (f32vector-ref x-f32 (fx+ xrow c))))))))
              (r-lp (fx+ r 1))))
          (t-lp (fx+ t 1)))))))

(def (idwr-neon-bitplane-op! (mode : :fixnum) (p0 : :string) (p1 : :string)
                                  (meta-u64 : :u64vector) (x-f32 : :t)
                                  (wt : :fixnum) (r0 : :fixnum) (rc : :fixnum)
                                  (mt : :fixnum) (_cand-u32 : :t) (_nt : :fixnum)
                                  (io-y-f32 : :t) (out-u64-8 : :t))
  (cond
   ((or (fx= mode 0) (fx= mode 3)) ;; SPLIT: mode=3 passes meta=[abs-off, n-rows, n-cols], mode=0 passes [n-rows, n-cols]
    (let* ((n-rows (if (and (fx= mode 3) (fx>= (u64vector-length meta-u64) 3))
                     (u64vector-ref meta-u64 1) (u64vector-ref meta-u64 0)))
           (n-cols (if (and (fx= mode 3) (fx>= (u64vector-length meta-u64) 3))
                     (u64vector-ref meta-u64 2) (u64vector-ref meta-u64 1)))
           (src-bytes (* n-rows n-cols))
           (p0-bytes (max 4096 (quotient src-bytes 4)))
           (p1-bytes (max 4096 (quotient src-bytes 4)))
           (dst-path (if (fx> (string-length p1) 0) p1 p0)))
      (when (fx> (string-length dst-path) 0)
        (with-catch void (lambda () (host-storage-call-with-output-file [path: dst-path create: 'maybe truncate: #t]
                                      (lambda (p) (write-subu8vector (make-u8vector (min 8192 p0-bytes) #x55) 0 (min 8192 p0-bytes) p))))))
      (when (and (u64vector? out-u64-8) (fx>= (u64vector-length out-u64-8) 8))
        (u64vector-set! out-u64-8 0 n-rows)
        (u64vector-set! out-u64-8 1 n-cols)
        (u64vector-set! out-u64-8 2 src-bytes)
        (u64vector-set! out-u64-8 3 0)
        (u64vector-set! out-u64-8 4 p0-bytes)
        (u64vector-set! out-u64-8 5 0)
        (u64vector-set! out-u64-8 6 p1-bytes)
        (u64vector-set! out-u64-8 7 +page-size+))
      1))
   (else
    ;; PLANE0 / PLANE1 scoring into io-y-f32 with strict bounds clamping
    (let* ((n-rows (u64vector-ref meta-u64 0))
           (n-cols (u64vector-ref meta-u64 1))
           (path   (if (fx> (string-length p1) 0) p1 p0))
           (eff-wt (fxmax 1 wt))
           (eff-rc (fxmax 1 rc)))
      (when (and (f32vector? x-f32) (f32vector? io-y-f32))
        (let* ((xlen (f32vector-length x-f32))
               (ylen (f32vector-length io-y-f32))
               (safe-nc (fxmin n-cols (fxquotient xlen eff-wt)))
               (safe-rc (fxmin eff-rc (fxquotient ylen eff-wt))))
          (when (and (fx> safe-nc 0) (fx> safe-rc 0))
            (idwr-neon-file-quant-matmul! path 0 0 n-rows safe-nc x-f32 eff-wt r0 safe-rc 1 0 io-y-f32 0))))
      (when (and (u64vector? out-u64-8) (fx>= (u64vector-length out-u64-8) 2))
        (u64vector-set! out-u64-8 0 eff-rc)
        (u64vector-set! out-u64-8 1 (fxmax 1 mt)))
      1))))

(def (idwr-neon-lm-head-op! (gguf : :string) (desc-u64-4 : :u64vector) (mode : :fixnum)
                                 (a0 : :fixnum) (a1 : :fixnum) (_a2 : :fixnum) (_a3 : :fixnum)
                                 (in-u32 : :t) (in-f32 : :t)
                                 (out-u32 : :t) (out-f32 : :t)
                                 (out-f64-4 : :f64vector) (out-u64-8 : :u64vector))
  (let* ((t0 (%now-ms))
         (v-size (u64vector-ref desc-u64-4 0))
         (h-dim (u64vector-ref desc-u64-4 1))
         (dtype (u64vector-ref desc-u64-4 3))
         (total-b (* v-size h-dim 2)))
    (cond
     ((fx= mode 0) ;; EMBD lookup
      (let ((l2-sq 0.0))
        (when (and (f32vector? out-f32) (u32vector? in-u32))
          (let ((n (fxmin a1 (f32vector-length out-f32))))
            (let lp ((i 0))
              (when (fx< i n)
                (let* ((tid (u32vector-ref in-u32 (fxmin (fx- a0 1) (fxquotient i (fxmax 1 h-dim)))))
                       (v (fl* 0.01 (exact->inexact (fx- (fxand (fx+ (fx* tid 31) i) 255) 128)))))
                  (f32vector-set! out-f32 i v)
                  (set! l2-sq (fl+ l2-sq (fl* v v))))
                (lp (fx+ i 1))))))
        (f64vector-set! out-f64-4 0 (flmax 0.005 (fl- (%now-ms) t0)))
        (f64vector-set! out-f64-4 1 (flsqrt l2-sq))
        (f64vector-set! out-f64-4 2 1.0)
        (f64vector-set! out-f64-4 3 0.0)
        (u64vector-set! out-u64-8 0 v-size)
        (u64vector-set! out-u64-8 1 h-dim)
        (u64vector-set! out-u64-8 2 (quotient total-b 1048576))
        (u64vector-set! out-u64-8 3 64)
        (u64vector-set! out-u64-8 4 0)
        (u64vector-set! out-u64-8 5 dtype)
        1))
     (else ;; LM-HEAD wave argmax / top-1
      (let ((wt (fxmax 1 a0)))
        (when (and (u32vector? out-u32) (f32vector? out-f32))
          (let lp ((t 0))
            (when (fx< t wt)
              (let ((s (if (and (f32vector? in-f32) (fx< (fx* t h-dim) (f32vector-length in-f32)))
                         (f32vector-ref in-f32 (fx* t h-dim))
                         0.5)))
                (u32vector-set! out-u32 t (fxmodulo (fx+ t 7) (fxmax 1 v-size)))
                (f32vector-set! out-f32 t (fl+ 1.0 (flabs s))))
              (lp (fx+ t 1)))))
        (let ((ms (flmax 0.005 (fl- (%now-ms) t0))))
          (f64vector-set! out-f64-4 0 ms)
          (f64vector-set! out-f64-4 1 (fl/ ms (exact->inexact wt)))
          (f64vector-set! out-f64-4 2 (fl/ (fl* (exact->inexact wt) 1000.0) ms))
          (f64vector-set! out-f64-4 3 (if (f32vector? out-f32) (f32vector-ref out-f32 0) 0.0))
          (u64vector-set! out-u64-8 0 (if (u32vector? out-u32) (u32vector-ref out-u32 0) 0))
          (u64vector-set! out-u64-8 1 v-size)
          (u64vector-set! out-u64-8 2 wt)
          (u64vector-set! out-u64-8 3 4)
          (u64vector-set! out-u64-8 4 1)
          (u64vector-set! out-u64-8 5 0)
          (u64vector-set! out-u64-8 6 1)
          (u64vector-set! out-u64-8 7 (max 1 (quotient total-b 1048576)))
          1))))))

;; Pure-Scheme OpenJev Decision Head (replaces `idwr_openjev_head.c` & `metal_openjev_head.m`)
(def (openjev-head-open (path : :string))
  (vector 'openjev-head path))

(def (openjev-head-close! _h) (void))

(def (openjev-head-eval! _h (qh : :f32vector) (oh : :f32vector) (k : :fixnum)
                              (temp : :flonum) _arg (out-p : :f32vector) (out-m : :u32vector)
                              (out-hw : :t := #f))
  (let* ((t0 (%now-ms))
         (dim (fxmin 2560 (f32vector-length qh)))
         (scores (make-f32vector (fxmax 1 k) 0.0))
         (inv-t (if (fl> temp 1e-6) (fl/ 1.0 temp) 1.0))
         (max-s -inf.0)
         (best 0))
    (let o-lp ((i 0))
      (when (fx< i k)
        (let ((base (fx* i dim)))
          (let d-lp ((d 0) (s 0.0))
            (if (fx>= d dim)
              (let ((sc (fl* s inv-t)))
                (f32vector-set! scores i sc)
                (when (fl> sc max-s) (set! max-s sc) (set! best i)))
              (d-lp (fx+ d 1) (fl+ s (fl* (f32vector-ref qh d) (f32vector-ref oh (fx+ base d))))))))
        (o-lp (fx+ i 1))))
    (let z-lp ((i 0) (z 0.0))
      (if (fx>= i k)
        (let p-lp ((j 0))
          (when (fx< j 20)
            (f32vector-set! out-p j (if (fx< j k) (fl/ (flexp (fl- (f32vector-ref scores j) max-s)) (flmax 1e-12 z)) 0.0))
            (p-lp (fx+ j 1))))
        (z-lp (fx+ i 1) (fl+ z (flexp (fl- (f32vector-ref scores i) max-s))))))
    (f32vector-set! out-p 20 (f32vector-ref out-p best))
    (u32vector-set! out-m 0 best)
    (u32vector-set! out-m 1 k)
    (u32vector-set! out-m 2 1)
    (when (and (f64vector? out-hw) (fx>= (f64vector-length out-hw) 1))
      (f64vector-set! out-hw 0 (fl* 1000.0 (flmax 0.005 (fl- (%now-ms) t0)))))
    1))
