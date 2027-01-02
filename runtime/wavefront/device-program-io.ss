;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constants, Vector-Grow Utilities, Wake-Pipe Registry, Striped Async
;;; `F_NOCACHE` I/O Engine & Op-Vector Encoder (`runtime/wavefront/device-program-io.ss`).
;;; Split from `device-program.ss` while keeping `(defstruct gpu-program ...)`
;;; in-place inside `device-program.ss` for 100% struct ABI stability across
;;; all importers.

(import (only-in :clan/poo/object .@)
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! pack-gpu-dispatch-256b!
                 pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!
                 f32->u32-bits)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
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
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        "unified-wave-compiler.ss")

(export
  +batch-scratch-cap+ +emmu-kv-plan-bytes+
  +lean-moe-tmp-bytes+ +max-moe-tmp-bytes+ +default-prefill-chunk-cap+
  %platform-initial-batch-cap-impl
  %ensure-vec-cap! %ensure-u32-cap %ensure-s32-cap %ensure-f32-cap
  %now-ms %put-u32! %write-blit-copy! %write-blit-zero! %write-compute-rec!
  %gpu-prog-mtp-warm-ref %gpu-prog-mtp-warm-set!
  %gpu-prog-suppress-advise-set! %gpu-prog-suppress-advise?
  %attach-gpu-prog-wake-pipe! %detach-gpu-prog-wake-pipe!
  %gpu-prog-clear-tables!
  %gpu-prog-wake-wait-ticket!
  %dev-copy-mmap-stripes-async!
  %dev-poll-async-io-tickets!
  %dev-await-async-io-tickets!
  %build-op-u32vector
  %pso-cache-load-library!
  %pso-cache-compile!
  %pso-cache-register-amx!
  %pso-cache-resolve!
  %oopp-zero-lkv!
  %oopp-fill-lkv!
  %oopp-shift-lkv!
  %oopp-advance-lkv!
  %oopp-snapshot-lkv
  %oopp-restore-lkv!
  %submit-blit-pairs!)

(def +io-none-buf+              #xFFFFFFFF)
(def +batch-scratch-cap+        (* 512 1024))
(def +emmu-kv-plan-bytes+       1120)
(def +lean-moe-tmp-bytes+       (* 4 1024 1024))
(def +max-moe-tmp-bytes+        (* 64 1024 1024))
(def +default-prefill-chunk-cap+ 2048)

(def (%platform-initial-batch-cap-impl ovr lean-cap)
  (let* ((plat (active-execution-platform))
         (mb   (and plat (.@ plat max-batch)))
         (base (if (and (fixnum? mb) (> mb 0)) mb lean-cap)))
    (if (and (fixnum? ovr) (fx> ovr 0))
      (fxmax lean-cap (fxmin +default-prefill-chunk-cap+ (:- ovr :fixnum)))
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
(def (%put-u32! u off val) (u8-put-u32-le! u off val))

(def (%write-blit-copy! tape idx src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (pack-gpu-blit-copy-256b! tape idx src-h dst-h sz src-off dst-off))

(def (%write-blit-zero! tape idx dst-h (sz 0) (dst-off 0))
  (pack-gpu-blit-zero-256b! tape idx dst-h sz dst-off))

(def (%write-compute-rec! tape idx kind pso gx gy gz bx by bz bufs imms)
  (pack-gpu-dispatch-256b! tape idx kind pso gx gy gz bx by bz bufs imms))

;; Side tables keyed by `gpu-program` identity (`eq?`).
(def +gpu-prog-mtp-warm-table+ (make-concurrent-table 16 eq? eq?-hash))
(def +gpu-prog-wake-table+ (make-concurrent-table 16 eq? eq?-hash))
(def +gpu-prog-suppress-advise-table+ (make-concurrent-table 16 eq? eq?-hash))

(def (%attach-gpu-prog-wake-pipe! prog dev) => :void
  (with-catch
    (lambda (_e) (void))
    (lambda ()
      (let-values (((idev ofd) (host-wake-pipe-open)))
        (if (and (host-device-foreign-handle? idev) (fixnum? ofd) (fx>= ofd 0))
          (let ((rc (blind-gpu-dev-bind-file-range!
                      dev "" ofd (bitwise-ior #x0200000000000000 1))))
            (if (and (fixnum? rc) (fx= rc 0))
              (concurrent-table-set! +gpu-prog-wake-table+ prog (vector idev (make-u8vector 64 0)))
              (host-wake-pipe-close! idev)))
          (host-wake-pipe-close! idev)))))
  (void))

(def (%detach-gpu-prog-wake-pipe! prog dev) => :void
  (let ((wp (concurrent-table-ref +gpu-prog-wake-table+ prog #f)))
    (when wp
      (concurrent-table-delete! +gpu-prog-wake-table+ prog)
      (with-catch
        (lambda (_e) (void))
        (lambda ()
          (blind-gpu-dev-bind-file-range!
            dev "" #xFFFFFFFF (bitwise-ior #x0200000000000000 3))
          (host-wake-pipe-close! (vector-ref wp 0))))))
  (void))

(def (%gpu-prog-mtp-warm-ref prog) => :boolean
  (and prog (concurrent-table-ref +gpu-prog-mtp-warm-table+ prog #f) #t))

(def (%gpu-prog-mtp-warm-set! prog (flag : :boolean := #t)) => :void
  (when prog
    (if flag
      (concurrent-table-set! +gpu-prog-mtp-warm-table+ prog #t)
      (concurrent-table-delete! +gpu-prog-mtp-warm-table+ prog)))
  (void))

(def (%gpu-prog-suppress-advise-set! prog flag?)
  (when prog
    (if flag?
      (concurrent-table-set! +gpu-prog-suppress-advise-table+ prog #t)
      (concurrent-table-delete! +gpu-prog-suppress-advise-table+ prog)))
  (void))

(def (%gpu-prog-suppress-advise? prog) => :boolean
  (and prog (concurrent-table-ref +gpu-prog-suppress-advise-table+ prog #f) #t))

(def (%gpu-prog-clear-tables! prog) => :void
  (concurrent-table-delete! +gpu-prog-mtp-warm-table+ prog)
  (concurrent-table-delete! +gpu-prog-suppress-advise-table+ prog)
  (void))

;; Non-blocking N:M Actor GPU wait: parks only the calling green thread on
;; `HostWakePipeCap.` with 0 Gambit SMP carrier pinning.
(def (%gpu-prog-wake-wait-ticket! prog dev tk)
  (let ((wp (concurrent-table-ref +gpu-prog-wake-table+ prog #f)))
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

;; Unified SSOT striped non-blocking async `F_NOCACHE` tensor submitter.
(def (%dev-copy-mmap-stripes-async!
       dev (mmap-idx : :fixnum) (src-base : :integer)
       (dst-buf : :fixnum) (dst-base : :integer) (tbytes : :integer)
       (tks : :s32vector) (n-tks : :fixnum)
       (stripe-sz : :integer := +actor-staging-nvme-stripe-bytes+)) => :fixnum
  (if (or (not dev) (fx< mmap-idx 0) (fx< dst-buf 0) (<= tbytes 0))
    n-tks
    (let ((nst (actor-staging-stripe-count tbytes stripe-sz))
          (cap (s32vector-length tks))
          (cur n-tks))
      (do ((si 0 (fx+ si 1))) ((fx>= si nst))
        (let-values (((off len) (actor-staging-stripe-bounds tbytes stripe-sz si)))
          (when (> len 0)
            (let ((tk (if (fx< cur cap)
                        (blind-gpu-dev-copy-buf!
                          dev (bitwise-ior #xE0000000 mmap-idx) (+ src-base off)
                          dev dst-buf (+ dst-base off) len)
                        -1)))
              (if (and (fixnum? tk) (fx>= tk #x40000000))
                (begin
                  (s32vector-set! tks cur tk)
                  (set! cur (fx+ cur 1)))
                (let ((rc (blind-gpu-dev-copy-buf!
                            dev (bitwise-ior #xC0000000 mmap-idx) (+ src-base off)
                            dev dst-buf (+ dst-base off) len)))
                  (when (not (fx= rc 0))
                    (error "gpu-prog-copy-mmap-stripes-async!: direct stripe copy failed"
                           mmap-idx si rc))))))))
      cur)))

;; Wait-free non-blocking poll across `tickets[0..n-1]`.
(def (%dev-poll-async-io-tickets! dev (tickets : :s32vector) (n : :fixnum)) => :fixnum
  (if (or (not dev) (fx<= n 0))
    0
    (let ((pend 0) (err 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i n) (if (fx< err 0) err (if (fx> pend 0) 1 0)))
        (let ((tk (s32vector-ref tickets i)))
          (when (fx>= tk 0)
            (let ((st (blind-gpu-dev-poll-ticket dev tk)))
              (cond
                ((fx= st 1) (s32vector-set! tickets i -1))
                ((fx< st 0) (s32vector-set! tickets i -1) (when (fx= err 0) (set! err st)))
                (else (set! pend (fx+ pend 1)))))))))))

;; Cooperatively await `N` pending async `F_NOCACHE` I/O tickets without pinning SMP carriers.
(def (%dev-await-async-io-tickets! prog dev (tickets : :s32vector) (n : :fixnum)) => :fixnum
  (if (or (not dev) (fx<= n 0))
    0
    (let ((wp  (concurrent-table-ref +gpu-prog-wake-table+ prog #f))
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

(def (%build-op-u32vector op-kind bufs weights u-params f-params wdts nw strides nb)
  (let ((v (make-u32vector 40 0)))
    (u32vector-set! v 0 op-kind)
    (do ((i 0 (+ i 1))) ((= i 8))
      (u32vector-set! v (+ 1 i) +io-none-buf+)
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
    v))

;; Pure PSO library/cache management helpers extracted from `device-program.ss`.
(def (%pso-cache-load-library! dev pso-cache amx-cache lib-slot shader-src fast-math)
  (let ((rc (blind-gpu-dev-load-library! dev lib-slot shader-src fast-math)))
    (when (= rc 0)
      (hash-clear! pso-cache)
      (when (= lib-slot 1)
        (hash-clear! amx-cache)))
    rc))

(def (%pso-cache-compile! dev shader-src fn-name)
  (let ((rc (blind-gpu-dev-load-library! dev 7 shader-src 0)))
    (if (< rc 0) rc (blind-gpu-dev-resolve-pso! dev 7 fn-name 0 0 0 0))))

(def (%pso-cache-register-amx! dev amx-cache spec-kind tt shader-src fn-name)
  (let ((pid (%pso-cache-compile! dev shader-src fn-name)))
    (if (< pid 0)
      pid
      (begin
        (hash-put! amx-cache (cons spec-kind tt) pid)
        0))))

(def (%pso-cache-resolve! dev pso-cache amx-cache lib-slot fn-name spec-kind has-tt tt has-b64 b64)
  (let ((amx-hit (and (>= spec-kind 0) (hash-get amx-cache (cons spec-kind tt)))))
    (if amx-hit
      amx-hit
      (let* ((key (list lib-slot fn-name has-tt tt has-b64 b64))
             (hit (hash-get pso-cache key)))
        (if hit
          hit
          (let ((pid (blind-gpu-dev-resolve-pso! dev lib-slot fn-name has-tt tt has-b64 b64)))
            (when (>= pid 0)
              (hash-put! pso-cache key pid)
              (when (>= spec-kind 0)
                (hash-put! amx-cache (cons spec-kind tt) pid)))
            pid))))))

;; Pure OOPP per-layer KV cursor helpers & batch blit tape builder.
(def (%oopp-zero-lkv! lkv)
  (do ((i 0 (+ i 1))) ((= i (u32vector-length lkv))) (u32vector-set! lkv i 0)))

(def (%oopp-fill-lkv! lkv val)
  (do ((i 0 (+ i 1))) ((= i (u32vector-length lkv))) (u32vector-set! lkv i val)))

(def (%oopp-shift-lkv! lkv delta)
  (do ((i 0 (+ i 1))) ((= i (u32vector-length lkv)))
    (u32vector-set! lkv i (max 0 (+ (u32vector-ref lkv i) delta)))))

(def (%oopp-advance-lkv! lkv cb layer-tokens-vec comp?)
  (let ((nl (min (u32vector-length lkv) (vector-length layer-tokens-vec)))
        (c? comp?))
    (do ((l 0 (+ l 1))) ((= l nl))
      (let ((bl (vector-ref layer-tokens-vec l)))
        (u32vector-set! lkv l (+ (u32vector-ref lkv l) bl))
        (when (< bl cb) (set! c? #t))))
    c?))

(def (%oopp-snapshot-lkv src)
  (let* ((len (u32vector-length src))
         (cp  (make-u32vector len 0)))
    (do ((i 0 (+ i 1))) ((= i len)) (u32vector-set! cp i (u32vector-ref src i)))
    cp))

(def (%oopp-restore-lkv! dst np lkv-snap)
  (if (u32vector? lkv-snap)
    (let ((n (min (u32vector-length dst) (u32vector-length lkv-snap))))
      (do ((i 0 (+ i 1))) ((= i n)) (u32vector-set! dst i (u32vector-ref lkv-snap i))))
    (%oopp-fill-lkv! dst np)))

(def (%submit-blit-pairs! dev pairs wait-fn)
  (if (null? pairs) 0
    (let* ((nd (length pairs)) (tape (make-u8vector (* nd 256) 0)))
      (let lp ((xs pairs) (i 0))
        (when (pair? xs) (%write-blit-copy! tape i (caar xs) (cdar xs)) (lp (cdr xs) (+ i 1))))
      (let ((tk (blind-gpu-dev-submit-tape! dev tape nd)))
        (if (< tk 0) -2 (begin (wait-fn tk) 0))))))
