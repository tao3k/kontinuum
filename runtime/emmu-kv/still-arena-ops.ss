;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Zero-FFI Still-Memory & File-Backed Slab Arena Ops
;;; (`runtime/emmu-kv/still-arena-ops.ss`, ADR-0207).
;;;
;;; Replaces all 5 `c-kont-mmap-*` bindings from deleted `csrc/ffi-shm.ss`:
;;;   - Anonymous True-SMP arenas (`mode == 2`): non-moving Gambit `##still-copy`
;;;     `u8vector`s backed by 4 GiB-strided 16 KiB-aligned synthetic addresses
;;;     (`id << 32 | off`) with O(1) bounds-checked interior resolution and
;;;     inlined `subu8vector-move!` (0 syscalls, 0 raw pointers, 0 UAF).
;;;   - File-backed shared slab rings (`mode == 0/1`, `path != ""`): Gerbil
;;;     stdlib `:std/os/file` + `:std/os/device` + `:std/os/fcntl` +
;;;     `:std/os/flock` for durable cross-process visibility & atomic u64 CAS
;;;     (ZERO project C FFI!).

(import (only-in :std/os/file
                 open-file-device file-device-seek
                 O_RDWR SEEK_SET SEEK_END)
        (only-in :std/os/fcntl O_CREAT O_TRUNC)
        (only-in :std/os/device device-read device-write device-close)
        (only-in :std/os/flock flock flock/block LOCK_EX LOCK_UN)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u64-le u8-put-u64-le!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine
                 make-shm-mmap-ops))

(export still-arena-open
        still-arena-close
        still-arena-atomic-u64
        still-arena-copy-u8
        still-arena-memcpy-addr
        %still-shm-mmap-ops
        %still-arena-mmap-ops)

(def +arena-page-bytes+ 16384)
(def +arena-id-shift+   32)
(def +arena-off-mask+   #xFFFFFFFF)
(def +u64-mask+         #xFFFFFFFFFFFFFFFF)

;; Entry: `kind` is `'mem` (`buf` = still u8vector, `dev` = #f) or `'file` (`dev` = FileDevice).
(defstruct arena-slot (id kind size buf dev mu) final: #t)

(def %reg-mu   (make-mutex 'still-arena-reg))
(def %reg-tbl  (make-hash-table-eqv))
(def %reg-next 1)

(def (%alloc-id!)
  (let ((id %reg-next))
    (set! %reg-next (fx+ id 1))
    id))

(def (%lookup-addr addr)
  (if (or (not (integer? addr)) (<= addr 0))
    (values #f 0)
    (let* ((id  (arithmetic-shift addr (- +arena-id-shift+)))
           (off (bitwise-and addr +arena-off-mask+)))
      (mutex-lock! %reg-mu)
      (let ((sl (hash-get %reg-tbl id)))
        (mutex-unlock! %reg-mu)
        (values sl off)))))

(def (%dev-read-exact! dev off buf u8off len)
  (file-device-seek dev off SEEK_SET)
  (let lp ((got 0))
    (if (fx>= got len)
      #t
      (let ((n (device-read dev buf (fx+ u8off got) (fx+ u8off len))))
        (if (and (fixnum? n) (fx> n 0))
          (lp (fx+ got n))
          #f)))))

(def (%dev-write-exact! dev off buf u8off len)
  (file-device-seek dev off SEEK_SET)
  (let lp ((put 0))
    (if (fx>= put len)
      #t
      (let ((n (device-write dev buf (fx+ u8off put) (fx+ u8off len))))
        (if (and (fixnum? n) (fx> n 0))
          (lp (fx+ put n))
          #f)))))

;; Signature matches `c-kont-mmap-open`: `(path total-bytes mode out-u64-2) -> 1 | 0`.
(def (still-arena-open (path : :string) total-bytes (mode : :fixnum) (out-u64 : :u64vector))
  (cond
    ((fx< (u64vector-length out-u64) 2) 0)
    ;; Mode 2: anonymous page-aligned still `u8vector` in True-SMP heap (0 syscalls).
    ((fx= mode 2)
     (let* ((req (if (<= total-bytes 0) +arena-page-bytes+ total-bytes))
            (sz  (* (quotient (+ req (- +arena-page-bytes+ 1)) +arena-page-bytes+)
                    +arena-page-bytes+))
            (buf (##still-copy (make-u8vector sz 0))))
       (mutex-lock! %reg-mu)
       (let* ((id   (%alloc-id!))
              (base (arithmetic-shift id +arena-id-shift+))
              (sl   (make-arena-slot id 'mem sz buf #f (make-mutex 'still-arena-mem))))
         (hash-put! %reg-tbl id sl)
         (mutex-unlock! %reg-mu)
         (u64vector-set! out-u64 0 base)
         (u64vector-set! out-u64 1 sz)
         1)))
    ;; Mode 0 (attach) / Mode 1 (create): file-backed via Gerbil `:std/os/file`.
    ((fx= (string-length path) 0) 0)
    (else
     (with-catch
       (lambda (_) 0)
       (lambda ()
         (let* ((create? (fx= mode 1))
                (flags   (if create? (fxior O_RDWR O_CREAT O_TRUNC) O_RDWR))
                (dev     (open-file-device path flags #o600)))
           (let ((sz (if create?
                       (if (<= total-bytes 0)
                         0
                         (begin
                           (%dev-write-exact! dev (- total-bytes 1) (u8vector 0) 0 1)
                           total-bytes))
                       (file-device-seek dev 0 SEEK_END))))
             (if (<= sz 0)
               (begin
                 (device-close dev)
                 (when (and create? (file-exists? path)) (delete-file path))
                 0)
               (begin
                 (mutex-lock! %reg-mu)
                 (let* ((id   (%alloc-id!))
                        (base (arithmetic-shift id +arena-id-shift+))
                        (sl   (make-arena-slot id 'file sz #f dev (make-mutex 'still-arena-file))))
                   (hash-put! %reg-tbl id sl)
                   (mutex-unlock! %reg-mu)
                   (u64vector-set! out-u64 0 base)
                   (u64vector-set! out-u64 1 sz)
                   1))))))))))

(def (still-arena-close addr _total-bytes (path : :string) (do-unlink : :fixnum))
  (let-values (((sl _off) (%lookup-addr addr)))
    (when sl
      (mutex-lock! %reg-mu)
      (hash-remove! %reg-tbl (arena-slot-id sl))
      (mutex-unlock! %reg-mu)
      (when (eq? (arena-slot-kind sl) 'file)
        (let ((mu (arena-slot-mu sl)))
          (mutex-lock! mu)
          (with-catch (lambda (_) (void))
                      (lambda () (device-close (arena-slot-dev sl))))
          (mutex-unlock! mu)))))
  (when (and (not (fx= do-unlink 0)) (fx> (string-length path) 0) (file-exists? path))
    (with-catch (lambda (_) (void)) (lambda () (delete-file path))))
  (void))

;; Atomic 64-bit op (`0=load, 1=store, 2=cas, 3=fetch-add`) at `addr + off`.
(def (still-arena-atomic-u64 addr off (op : :fixnum) expected desired)
  (let-values (((sl base-off) (%lookup-addr addr)))
    (if (not sl)
      0
      (let ((aoff (+ base-off off))
            (sz   (arena-slot-size sl))
            (mu   (arena-slot-mu sl)))
        (if (or (< aoff 0) (> (+ aoff 8) sz))
          0
          (let ((apply-op
                  (lambda (cur)
                    (cond
                      ((fx= op 0) (values cur #f cur))
                      ((fx= op 1) (let ((d (bitwise-and desired +u64-mask+))) (values d #t d)))
                      ((fx= op 2)
                       (let ((exp (bitwise-and expected +u64-mask+)))
                         (if (= cur exp)
                           (values (bitwise-and desired +u64-mask+) #t cur)
                           (values cur #f cur))))
                      ((fx= op 3)
                       (values (bitwise-and (+ cur desired) +u64-mask+) #t cur))
                      (else (values cur #f 0))))))
            (if (eq? (arena-slot-kind sl) 'mem)
              (let ((buf (arena-slot-buf sl)))
                (mutex-lock! mu)
                (let-values (((nv write? ret) (apply-op (u8-ref-u64-le buf aoff))))
                  (when write? (u8-put-u64-le! buf aoff nv))
                  (mutex-unlock! mu)
                  ret))
              (let ((dev (arena-slot-dev sl))
                    (tmp (make-u8vector 8 0)))
                (mutex-lock! mu)
                (let ((ret
                        (with-catch
                          (lambda (_) 0)
                          (lambda ()
                            (flock/block dev LOCK_EX)
                            (let ((res
                                    (if (and (not (fx= op 1)) (not (%dev-read-exact! dev aoff tmp 0 8)))
                                      0
                                      (let ((cur (if (fx= op 1) 0 (u8-ref-u64-le tmp 0))))
                                        (let-values (((nv write? rv) (apply-op cur)))
                                          (when write?
                                            (u8-put-u64-le! tmp 0 nv)
                                            (%dev-write-exact! dev aoff tmp 0 8))
                                          rv)))))
                              (flock dev LOCK_UN)
                              res)))))
                  (mutex-unlock! mu)
                  ret)))))))))

;; `dir`: `0=u8->arena`, `1=arena->u8`, `2=memset(byte = u8off & 0xFF)`. Returns `1 | 0`.
(def (still-arena-copy-u8 addr off u8v (u8off : :fixnum) (len : :fixnum) (dir : :fixnum))
  (let-values (((sl base-off) (%lookup-addr addr)))
    (cond
      ((not sl) 0)
      ((fx= len 0) 1)
      ((fx< len 0) 0)
      (else
       (let ((aoff (+ base-off off))
             (sz   (arena-slot-size sl))
             (mu   (arena-slot-mu sl)))
         (cond
           ((or (< aoff 0) (> (+ aoff len) sz)) 0)
           ((fx= dir 2)
            (let ((fv (fxand u8off #xFF)))
              (if (eq? (arena-slot-kind sl) 'mem)
                (let ((buf (arena-slot-buf sl)))
                  (mutex-lock! mu)
                  (let lp ((i 0))
                    (when (fx< i len)
                      (u8vector-set! buf (fx+ aoff i) fv)
                      (lp (fx+ i 1))))
                  (mutex-unlock! mu)
                  1)
                (let ((dev (arena-slot-dev sl))
                      (blk (make-u8vector (fxmin len 65536) fv)))
                  (mutex-lock! mu)
                  (let ((ok (with-catch
                              (lambda (_) #f)
                              (lambda ()
                                (let lp ((rem len) (cur aoff))
                                  (if (fx<= rem 0)
                                    #t
                                    (let ((c (fxmin rem (u8vector-length blk))))
                                      (and (%dev-write-exact! dev cur blk 0 c)
                                           (lp (fx- rem c) (+ cur c))))))))))
                    (mutex-unlock! mu)
                    (if ok 1 0))))))
           ((or (not (u8vector? u8v))
                (fx< u8off 0)
                (fx> (fx+ u8off len) (u8vector-length u8v)))
            0)
           ((eq? (arena-slot-kind sl) 'mem)
            (let ((buf (arena-slot-buf sl)))
              (mutex-lock! mu)
              (cond
                ((fx= dir 0) (subu8vector-move! u8v u8off (fx+ u8off len) buf aoff))
                ((fx= dir 1) (subu8vector-move! buf aoff (fx+ aoff len) u8v u8off)))
              (mutex-unlock! mu)
              (if (or (fx= dir 0) (fx= dir 1)) 1 0)))
           (else
            (let ((dev (arena-slot-dev sl)))
              (mutex-lock! mu)
              (let ((ok (with-catch
                          (lambda (_) #f)
                          (lambda ()
                            (cond
                              ((fx= dir 0) (%dev-write-exact! dev aoff u8v u8off len))
                              ((fx= dir 1) (%dev-read-exact!  dev aoff u8v u8off len))
                              (else #f))))))
                (mutex-unlock! mu)
                (if ok 1 0))))))))))

(def (still-arena-memcpy-addr dst src len)
  (when (and (> dst 0) (> src 0) (> len 0))
    (let-values (((dsl doff) (%lookup-addr dst))
                 ((ssl soff) (%lookup-addr src)))
      (when (and dsl ssl
                 (<= (+ doff len) (arena-slot-size dsl))
                 (<= (+ soff len) (arena-slot-size ssl)))
        (cond
          ((and (eq? (arena-slot-kind dsl) 'mem) (eq? (arena-slot-kind ssl) 'mem))
           (if (eq? dsl ssl)
             (let ((mu (arena-slot-mu dsl)) (b (arena-slot-buf dsl)))
               (mutex-lock! mu)
               (subu8vector-move! b soff (+ soff len) b doff)
               (mutex-unlock! mu))
             (let* ((a (if (fx< (arena-slot-id dsl) (arena-slot-id ssl)) dsl ssl))
                    (b (if (eq? a dsl) ssl dsl)))
               (mutex-lock! (arena-slot-mu a))
               (mutex-lock! (arena-slot-mu b))
               (subu8vector-move! (arena-slot-buf ssl) soff (+ soff len) (arena-slot-buf dsl) doff)
               (mutex-unlock! (arena-slot-mu b))
               (mutex-unlock! (arena-slot-mu a)))))
          (else
           (let ((tmp (make-u8vector len 0)))
             (when (fx= (still-arena-copy-u8 src 0 tmp 0 len 1) 1)
               (still-arena-copy-u8 dst 0 tmp 0 len 0))))))))
  (void))

;; Ready-to-use `shm-mmap-ops` bundles for `shm-slab-lane.ss` and `emmu-arena-runtime.ss`.
(def %still-shm-mmap-ops
  (make-shm-mmap-ops still-arena-open
                     still-arena-close
                     still-arena-atomic-u64
                     still-arena-copy-u8
                     still-arena-memcpy-addr))

(def %still-arena-mmap-ops
  (make-shm-mmap-ops
    (lambda (path sz mode out-u64)
      (if (fx= (still-arena-open path sz mode out-u64) 1) 0 -1))
    (lambda (addr sz)
      (still-arena-close addr sz "" 0))
    still-arena-atomic-u64
    (lambda (addr u8v u8off len dir)
      (if (fx= (still-arena-copy-u8 addr 0 u8v u8off len dir) 1) 0 -1))
    (lambda (dst src len)
      (still-arena-memcpy-addr dst src len)
      0)))
