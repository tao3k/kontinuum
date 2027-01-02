;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Zero-FFI Still-Memory & File-Backed Slab Arena Ops
;;; (`runtime/emmu-kv/still-arena-ops.ss`, ADR-0207 / Wave-22 Ceiling XL).
;;;
;;; Replaces all 5 `c-kont-mmap-*` bindings from deleted `csrc/ffi-shm.ss`:
;;;   - Anonymous Actor-Fanout arenas (`mode == 2`): non-moving Gambit `##still-copy`
;;;     `u8vector`s backed by 4 GiB-strided 16 KiB-aligned synthetic addresses
;;;     (`id << 32 | off`, `size <= +arena-max-bytes+ < 2^32`) with O(1)
;;;     bounds-checked interior resolution and inlined `subu8vector-move!`
;;;     (0 syscalls, 0 raw pointers, 0 UAF).
;;;   - File-backed shared slab rings (`mode == 0/1`, `path != ""`): routed
;;;     through Tier-1 `HostBlockDeviceCap.` (`host.block-device`) with
;;;     `unwind-protect` advisory-lock/handle hygiene and acquire-release CAS
;;;     exact-once close (ZERO project C FFI, ZERO direct `:std/os/*`!).
;;;   - Exposes ADR-0203 `defmethod/tracked` `StillArenaEngine.` CLOS-MOP.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open host-block-device-seek
                 host-block-device-read host-block-device-write
                 host-block-device-lock! host-block-device-unlock!
                 host-block-device-close!)
        (only-in :clan/poo/object .def .o)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u64-le u8-put-u64-le!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        (only-in :tao3k/kontinuum/std/lease/shm-slab-engine
                 make-shm-mmap-ops)
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/lockfree-arena-directory/interface Feature)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-delete-file host-storage-file-exists?))

(export +arena-max-bytes+
        still-arena-open
        still-arena-close
        still-arena-atomic-u64
        still-arena-copy-u8
        still-arena-scatter-write-u8!
        still-arena-gather-read-u8!
        still-arena-borrow-fill-u8!
        still-arena-borrow-read-u8!
        still-arena-memcpy-addr
        still-arena-live-count
        still-arena-slot-open?
        StillArenaEngine.
        %still-shm-mmap-ops
        %still-arena-mmap-ops still-arena-ops-fault-count reset-still-arena-ops-fault-count!)

(def *still-arena-ops-fault-count* (make-atomic-fxbox 0))
(def (still-arena-ops-fault-count) => :fixnum (atomic-fxbox-ref *still-arena-ops-fault-count* (memory-order acquire)))
(def (reset-still-arena-ops-fault-count!) => :void (atomic-fxbox-set! *still-arena-ops-fault-count* 0 (memory-order release)) (void))
(def (%still-arena-ops-record-fault! _e) (atomic-fxbox-fetch-add! *still-arena-ops-fault-count* 1 (memory-order relaxed)) (void))
(def (%still-arena-ops-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *still-arena-ops-fault-count* 1 (memory-order relaxed)) 0) (def (%still-arena-ops-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *still-arena-ops-fault-count* 1 (memory-order relaxed)) #f)

(def +arena-page-bytes+ 16384)
(def +arena-id-shift+   32)
(def +arena-off-mask+   #xFFFFFFFF)
;; Largest 16 KiB-aligned size strictly < 2^32 (REQ-SASR-3 / M39c).
(def +arena-max-bytes+  #xFFFFC000)
(def +u64-mask+         #xFFFFFFFFFFFFFFFF)

;; Typed zero-Any slot record: `kind` is `'mem` (`buf` = still u8vector) or `'file` (`dev` = FileDevice).
(defstruct arena-slot
  ((id        : :fixnum)
   (kind      : :symbol)
   (size      : :t)
   (buf       : :t)
   (dev       : :t)
   (path      : :string)
   (mu        : :t)
   (closed-b  : :t)
   (readers-b : :t)
   (stripes   : :t))
  final: #t)

(def (%still-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt))))
    (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))

(def (%make-arena-stripes) => :vector
  (let* ((n (%still-pow2-cap (##current-vm-processor-count) 8 64))
         (v (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! v i (make-completion-fifo-gate 'still-arena-stripe))
        (lp (fx+ i 1))))
    v))

;; REQ-DELC-69: Wait-free COW arena slot directory (ZERO global `%reg-mu`).
(def %arena-dir (create-arena-directory))

(defrule (with-mutex-lock mu body ...)
  (with-completion-fifo-gate mu body ...))

(defrule (with-two-mutex-locks mu-a mu-b body ...)
  (with-completion-fifo-gate mu-a
    (with-completion-fifo-gate mu-b
      body ...)))

(defrule (with-flock-guard dev lock-mode body ...)
  (let ((%d dev))
    (host-block-device-lock! %d lock-mode)
    (unwind-protect
      (begin body ...)
      (with-catch %still-arena-ops-record-fault!
                  (lambda () (host-block-device-unlock! %d))))))

(def (%slot-open? (sl : arena-slot)) => :boolean
  (fx= (atomic-fxbox-ref sl.closed-b (memory-order acquire)) 0))

(defrule (with-arena-borrow sl on-closed body ...)
  (let* ((%sl  sl)
         (%tok (arena-borrow-enter-token! (arena-slot-closed-b %sl)
                                          (arena-slot-readers-b %sl))))
    (if (not %tok)
      on-closed
      (unwind-protect
        (begin body ...)
        (arena-borrow-exit-token! %tok)))))

(def (%lookup-addr addr)
  (if (or (not (integer? addr)) (<= addr 0))
    (values #f 0)
    (let* ((id  (:- (arithmetic-shift addr (- +arena-id-shift+)) :fixnum))
           (off (bitwise-and addr +arena-off-mask+))
           (sl  (arena-dir-lookup %arena-dir id)))
      (if (and sl (%slot-open? sl))
        (values sl off)
        (values #f 0)))))

(def (still-arena-live-count) => :fixnum
  (arena-dir-live-count %arena-dir))

(def (still-arena-slot-open? addr) => :boolean
  (let-values (((sl _off) (%lookup-addr addr)))
    (if sl #t #f)))

(def (%dev-read-exact! dev off buf u8off len)
  (host-block-device-seek dev off 'set)
  (let lp ((got 0))
    (if (fx>= got len)
      #t
      (let ((n (host-block-device-read dev buf (fx+ u8off got) (fx+ u8off len))))
        (if (and (fixnum? n) (fx> n 0))
          (lp (fx+ got n))
          #f)))))

(def (%dev-write-exact! dev off buf u8off len)
  (host-block-device-seek dev off 'set)
  (let lp ((put 0))
    (if (fx>= put len)
      #t
      (let ((n (host-block-device-write dev buf (fx+ u8off put) (fx+ u8off len))))
        (if (and (fixnum? n) (fx> n 0))
          (lp (fx+ put n))
          #f)))))

;; Signature matches `c-kont-mmap-open`: `(path total-bytes mode out-u64-2) -> 1 | 0`.
(def (still-arena-open (path : :string) total-bytes (mode : :fixnum) (out-u64 : :u64vector)) => :fixnum
  (cond
    ((fx< (u64vector-length out-u64) 2) 0)
    ((not (integer? total-bytes)) 0)
    ;; Mode 2: anonymous page-aligned still `u8vector` in Actor-Fanout heap (0 syscalls).
    ((fx= mode 2)
     (if (or (< total-bytes 0) (> total-bytes +arena-max-bytes+))
       0
       (let* ((req (if (= total-bytes 0) +arena-page-bytes+ total-bytes))
              (sz  (* (quotient (+ req (- +arena-page-bytes+ 1)) +arena-page-bytes+)
                      +arena-page-bytes+)))
         (if (or (<= sz 0) (> sz +arena-max-bytes+))
           0
           (let* ((buf (##still-copy (make-u8vector sz 0)))
                  (id  (arena-dir-alloc-id! %arena-dir))
                  (base (arithmetic-shift id +arena-id-shift+))
                  (sl  (make-arena-slot id 'mem sz buf #f ""
                                        (make-completion-fifo-gate 'still-arena-mem)
                                        (make-atomic-fxbox 0)
                                        (create-striped-atomic-bank)
                                        (%make-arena-stripes))))
             (arena-dir-register! %arena-dir id sl)
             (u64vector-set! out-u64 0 base)
             (u64vector-set! out-u64 1 sz)
             1)))))
    ;; Reject unknown open modes (REQ-SASR-3 / M39c).
    ((and (not (fx= mode 0)) (not (fx= mode 1))) 0)
    ;; Mode 0 (attach) / Mode 1 (create): file-backed via Tier-1 `HostBlockDeviceCap.`.
    ((fx= (string-length path) 0) 0)
    ((and (fx= mode 1) (or (<= total-bytes 0) (> total-bytes +arena-max-bytes+))) 0)
    (else
     (:- (with-catch
           %still-arena-ops-record-fault-zero!
           (lambda ()
             (let* ((create? (fx= mode 1))
                    (dev     (host-block-device-open path create?))
                    (committed? #f))
               (unwind-protect
                 (let ((sz (if create?
                             (if (%dev-write-exact! dev (- total-bytes 1) (u8vector 0) 0 1)
                               total-bytes
                               0)
                             (host-block-device-seek dev 0 'end))))
                   (if (or (<= sz 0) (> sz +arena-max-bytes+))
                     0
                     (let* ((id   (arena-dir-alloc-id! %arena-dir))
                            (base (arithmetic-shift id +arena-id-shift+))
                            (sl   (make-arena-slot id 'file sz #f dev path
                                                   (make-completion-fifo-gate 'still-arena-file)
                                                   (make-atomic-fxbox 0)
                                                   (create-striped-atomic-bank)
                                                   #f)))
                       (arena-dir-register! %arena-dir id sl)
                       (set! committed? #t)
                       (u64vector-set! out-u64 0 base)
                       (u64vector-set! out-u64 1 sz)
                       1)))
                 (unless committed?
                   (with-catch %still-arena-ops-record-fault! (lambda () (host-block-device-close! dev)))
                   (when (and create? (host-storage-file-exists? path))
                     (with-catch %still-arena-ops-record-fault! (lambda () (host-storage-delete-file path)))))))))
         :fixnum))))

;; Exact-once acquire-release CAS close with lock-free reader drain barrier (zero UAF),
;; buffer release, and ownership-verified file unlink.
(def (still-arena-close addr _total-bytes (path : :string) (do-unlink : :fixnum)) => :void
  (when (and (integer? addr) (> addr 0))
    (let* ((id (:- (arithmetic-shift addr (- +arena-id-shift+)) :fixnum))
           (sl (arena-dir-lookup %arena-dir id)))
      (when (and sl (arena-mark-closed! (arena-slot-closed-b sl)))
        (arena-dir-unregister! %arena-dir (arena-slot-id sl))
        (arena-drain-readers! (arena-slot-readers-b sl))
        (with-mutex-lock (arena-slot-mu sl)
          (arena-slot-buf-set! sl #f)
          (let ((dev (arena-slot-dev sl)))
            (when dev
              (arena-slot-dev-set! sl #f)
              (with-catch %still-arena-ops-record-fault!
                          (lambda () (host-block-device-close! dev))))))
        (let ((owned-path (arena-slot-path sl)))
          (when (and (eq? (arena-slot-kind sl) 'file)
                     (not (fx= do-unlink 0))
                     (fx> (string-length owned-path) 0)
                     (or (fx= (string-length path) 0)
                         (string=? owned-path path))
                     (host-storage-file-exists? owned-path))
            (with-catch %still-arena-ops-record-fault! (lambda () (host-storage-delete-file owned-path))))))))
  (void))

(def (%apply-u64-op cur (op : :fixnum) expected desired)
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
    (else (values cur #f 0))))

;; Atomic 64-bit op (`0=load, 1=store, 2=cas, 3=fetch-add`) at `addr + off`.
(def (still-arena-atomic-u64 addr off (op : :fixnum) expected desired)
  (if (not (integer? off))
    0
    (let-values (((sl base-off) (%lookup-addr addr)))
      (if (not sl)
        0
        (let ((aoff (+ base-off off))
              (sz   (arena-slot-size sl))
              (mu   (arena-slot-mu sl)))
          (if (or (< aoff 0) (> (+ aoff 8) sz))
            0
            (if (eq? (arena-slot-kind sl) 'mem)
              (with-arena-borrow sl 0
                (let* ((stripes (:- (arena-slot-stripes sl) :vector))
                       (smask (fx- (vector-length stripes) 1))
                       (smu (vector-ref stripes (fxand (fxarithmetic-shift (:- aoff :fixnum) -3) smask))))
                  (with-mutex-lock smu
                    (let ((buf (arena-slot-buf sl)))
                      (let-values (((nv write? ret) (%apply-u64-op (u8-ref-u64-le buf aoff) op expected desired)))
                        (when write? (u8-put-u64-le! buf aoff nv))
                        ret)))))
              (let ((tmp (make-u8vector 8 0)))
                (with-mutex-lock mu
                  (let ((dev (arena-slot-dev sl)))
                    (if (or (not (%slot-open? sl)) (not dev))
                      0
                      (with-catch
                        %still-arena-ops-record-fault-zero!
                        (lambda ()
                          (with-flock-guard dev 'exclusive
                            (if (and (not (fx= op 1)) (not (%dev-read-exact! dev aoff tmp 0 8)))
                              0
                              (let ((cur (if (fx= op 1) 0 (u8-ref-u64-le tmp 0))))
                                (let-values (((nv write? rv) (%apply-u64-op cur op expected desired)))
                                  (if write?
                                    (begin
                                      (u8-put-u64-le! tmp 0 nv)
                                      (if (%dev-write-exact! dev aoff tmp 0 8) rv 0))
                                    rv))))))))))))))))))

;; `dir`: `0=u8->arena`, `1=arena->u8`, `2=memset(byte = u8off & 0xFF)`. Returns `1 | 0`.
(def (still-arena-copy-u8 addr off u8v (u8off : :fixnum) (len : :fixnum) (dir : :fixnum)) => :fixnum
  (if (or (not (integer? off)) (fx< len 0) (fx< dir 0) (fx> dir 2))
    0
    (let-values (((sl base-off) (%lookup-addr addr)))
      (if (not sl)
        0
        (let ((aoff (+ base-off off))
              (sz   (arena-slot-size sl))
              (mu   (arena-slot-mu sl)))
          (cond
            ((or (< aoff 0) (> (+ aoff len) sz)) 0)
            ((fx= len 0)
             (:- (with-arena-borrow sl 0 1) :fixnum))
            ((fx= dir 2)
             (let ((fv (fxand u8off #xFF)))
               (if (eq? (arena-slot-kind sl) 'mem)
                 (:- (with-mutex-lock mu
                       (if (not (%slot-open? sl))
                         0
                         (let ((buf (arena-slot-buf sl)))
                           (let lp ((i 0))
                             (when (fx< i len)
                               (u8vector-set! buf (fx+ aoff i) fv)
                               (lp (fx+ i 1))))
                           1)))
                     :fixnum)
                 (let ((blk (make-u8vector (fxmin len 65536) fv)))
                   (:- (with-mutex-lock mu
                         (let ((dev (arena-slot-dev sl)))
                           (if (or (not (%slot-open? sl)) (not dev))
                             0
                             (if (with-catch
                                   %still-arena-ops-record-fault-false!
                                   (lambda ()
                                     (with-flock-guard dev 'exclusive
                                       (let lp ((rem len) (cur aoff))
                                         (if (fx<= rem 0)
                                           #t
                                           (let ((c (fxmin rem (u8vector-length blk))))
                                             (and (%dev-write-exact! dev cur blk 0 c)
                                                  (lp (fx- rem c) (+ cur c)))))))))
                               1
                               0))))
                       :fixnum)))))
            ((or (not (u8vector? u8v))
                 (fx< u8off 0)
                 (fx> (fx+ u8off len) (u8vector-length u8v)))
             0)
            ((eq? (arena-slot-kind sl) 'mem)
             (cond
               ((fx= dir 1)
                ;; REQ-DELC-69: 100% lock-free concurrent read copy under reader-borrow fence!
                (:- (with-arena-borrow sl 0
                      (subu8vector-move! (arena-slot-buf sl) aoff (fx+ aoff len) u8v u8off)
                      1)
                    :fixnum))
               ((fx= dir 0)
                (:- (with-arena-borrow sl 0
                      (with-mutex-lock mu
                        (subu8vector-move! u8v u8off (fx+ u8off len) (arena-slot-buf sl) aoff)
                        1))
                    :fixnum))
               (else 0)))
            (else
             (:- (with-mutex-lock mu
                   (let ((dev (arena-slot-dev sl)))
                     (if (or (not (%slot-open? sl)) (not dev))
                       0
                       (if (with-catch
                             %still-arena-ops-record-fault-false!
                             (lambda ()
                               (with-flock-guard dev (if (fx= dir 1) 'shared 'exclusive)
                                 (cond
                                   ((fx= dir 0) (%dev-write-exact! dev aoff u8v u8off len))
                                   ((fx= dir 1) (%dev-read-exact!  dev aoff u8v u8off len))
                                   (else #f)))))
                         1
                         0))))
                 :fixnum))))))))

;; Batch scatter-write `count` disjoint blocks into a single `'mem` or `'file` arena slot
;; under ONE `with-arena-borrow` + ONE `with-mutex-lock` (`0` redundant zero-fill when `len == bpb`).
;; Returns `0` on success, `-1` on any bounds/closed/write fault.
(def (still-arena-scatter-write-u8!
       base-addr (bpb : :fixnum)
       (bids-s32 : :s32vector) (bids-off : :fixnum)
       (srcs-vec : :vector) (lens-s32 : :s32vector)
       (count : :fixnum) (zero-u8 : :u8vector)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (fx< count 0) (fx<= bpb 0) (fx< bids-off 0)
         (fx> (fx+ bids-off count) (s32vector-length bids-s32))
         (fx> count (vector-length srcs-vec))
         (fx> count (s32vector-length lens-s32))
         (fx< (u8vector-length zero-u8) bpb))
     -1)
    (else
     (let-values (((sl base-off) (%lookup-addr base-addr)))
       (if (not sl)
         -1
         (let ((sz (arena-slot-size sl)))
           ;; Lock-free borrow-guarded disjoint slab scatter-write (`with-arena-borrow` pins
           ;; non-moving `sl.buf` against `still-arena-close` drain; 0 `sl.mu` contention).
           (if (eq? (arena-slot-kind sl) 'mem)
             (:- (with-arena-borrow sl -1
                   (let ((buf (arena-slot-buf sl)))
                     (if (or (not (%slot-open? sl)) (not (u8vector? buf)))
                       -1
                       (let ((b (:- buf :u8vector)))
                         ;; Pre-validate every block bounds before mutating a single byte.
                         (let vlp ((i 0))
                           (if (fx>= i count)
                             (let wlp ((j 0))
                               (if (fx>= j count)
                                 0
                                 (let* ((bid (s32vector-ref bids-s32 (##fx+ bids-off j)))
                                        (src (:- (##vector-ref srcs-vec j) :u8vector))
                                        (len (s32vector-ref lens-s32 j))
                                        (off (:- (+ base-off (* bid bpb)) :fixnum)))
                                   (when (##fx> len 0)
                                     (##subu8vector-move! src 0 len b off))
                                   (when (##fx< len bpb)
                                     (##subu8vector-move! zero-u8 0 (##fx- bpb len) b (##fx+ off len)))
                                   (wlp (##fx+ j 1)))))
                             (let ((bid (s32vector-ref bids-s32 (##fx+ bids-off i)))
                                   (src (##vector-ref srcs-vec i))
                                   (len (s32vector-ref lens-s32 i)))
                               (if (or (fx< bid 0) (not (u8vector? src))
                                       (fx< len 0) (fx> len bpb)
                                       (fx> len (u8vector-length (:- src :u8vector)))
                                       (> (+ base-off (* (+ bid 1) bpb)) sz))
                                 -1
                                 (vlp (##fx+ i 1))))))))))
                 :fixnum)
             (let lp ((i 0))
               (if (fx>= i count)
                 0
                 (let* ((bid (s32vector-ref bids-s32 (fx+ bids-off i)))
                        (src (vector-ref srcs-vec i))
                        (len (s32vector-ref lens-s32 i))
                        (off (* bid bpb)))
                   (if (or (fx< bid 0) (not (u8vector? src)) (fx< len 0) (fx> len bpb)
                           (and (fx> len 0)
                                (not (fx= (still-arena-copy-u8 base-addr off src 0 len 0) 1)))
                           (and (fx< len bpb)
                                (not (fx= (still-arena-copy-u8 base-addr (+ off len) zero-u8 0 (fx- bpb len) 0) 1))))
                     -1
                     (lp (fx+ i 1)))))))))))))

;; Lock-free batch gather-read of `count` blocks from a single `'mem` or `'file` arena slot.
;; `'mem` path runs under ONE `with-arena-borrow` with ZERO mutex locks (`REQ-DELC-69`),
;; pre-validating every block bounds before mutating a single destination byte.
;; Returns `0` on success, `-1` on any bounds/closed/read fault.
(def (still-arena-gather-read-u8!
       base-addr (bpb : :fixnum)
       (bids-s32 : :s32vector) (bids-off : :fixnum)
       (dsts-vec : :vector) (lens-s32 : :s32vector)
       (count : :fixnum)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (fx< count 0) (fx<= bpb 0) (fx< bids-off 0)
         (fx> (fx+ bids-off count) (s32vector-length bids-s32))
         (fx> count (vector-length dsts-vec))
         (fx> count (s32vector-length lens-s32)))
     -1)
    (else
     (let-values (((sl base-off) (%lookup-addr base-addr)))
       (if (not sl)
         -1
         (let ((sz (arena-slot-size sl)))
           (if (eq? (arena-slot-kind sl) 'mem)
             (:- (with-arena-borrow sl -1
                   (let ((buf (arena-slot-buf sl)))
                     (if (or (not (%slot-open? sl)) (not (u8vector? buf)))
                       -1
                       (let ((b (:- buf :u8vector)))
                         (let vlp ((i 0))
                           (if (fx>= i count)
                             (let rlp ((j 0))
                               (if (fx>= j count)
                                 0
                                 (let* ((bid (s32vector-ref bids-s32 (##fx+ bids-off j)))
                                        (dst (:- (##vector-ref dsts-vec j) :u8vector))
                                        (len (s32vector-ref lens-s32 j))
                                        (off (:- (+ base-off (* bid bpb)) :fixnum)))
                                   (when (##fx> len 0)
                                     (##subu8vector-move! b off (##fx+ off len) dst 0))
                                   (rlp (##fx+ j 1)))))
                             (let ((bid (s32vector-ref bids-s32 (##fx+ bids-off i)))
                                   (dst (##vector-ref dsts-vec i))
                                   (len (s32vector-ref lens-s32 i)))
                               (if (or (fx< bid 0) (not (u8vector? dst))
                                       (fx< len 0) (fx> len bpb)
                                       (fx> len (u8vector-length (:- dst :u8vector)))
                                       (> (+ base-off (* (+ bid 1) bpb)) sz))
                                 -1
                                 (vlp (##fx+ i 1))))))))))
                 :fixnum)
             (let lp ((i 0))
               (if (fx>= i count)
                 0
                 (let* ((bid (s32vector-ref bids-s32 (fx+ bids-off i)))
                        (dst (vector-ref dsts-vec i))
                        (len (s32vector-ref lens-s32 i))
                        (off (* bid bpb)))
                   (if (or (fx< bid 0) (not (u8vector? dst)) (fx< len 0) (fx> len bpb)
                           (fx> len (u8vector-length (:- dst :u8vector)))
                           (> (+ base-off (* (+ bid 1) bpb)) sz)
                           (and (fx> len 0)
                                (not (fx= (still-arena-copy-u8 base-addr off dst 0 len 1) 1))))
                     -1
                     (lp (fx+ i 1)))))))))))))

;; Borrow-guarded zero-copy direct-into-slab fill (`0` `sl.mu` locks, UAF-free against
;; `still-arena-close` drain). Invokes `(fill-fn backing-u8 base-off bpb bids-s32 bids-off count zero-u8)`.
;; Returns `0` on success, `-2` for file-backed arenas (caller falls back to pooled write), `-1` on fault.
(def (still-arena-borrow-fill-u8!
       base-addr (bpb : :fixnum)
       (bids-s32 : :s32vector) (bids-off : :fixnum)
       (count : :fixnum) (zero-u8 : :u8vector)
       (fill-fn : :procedure)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (fx< count 0) (fx<= bpb 0) (fx< bids-off 0)
         (fx> (fx+ bids-off count) (s32vector-length bids-s32))
         (fx< (u8vector-length zero-u8) bpb))
     -1)
    (else
     (let-values (((sl base-off) (%lookup-addr base-addr)))
       (cond
         ((not sl) -1)
         ((not (eq? (arena-slot-kind sl) 'mem)) -2)
         (else
          (let ((sz (arena-slot-size sl)))
            (:- (with-arena-borrow sl -1
                  (let ((buf (arena-slot-buf sl)))
                    (if (or (not (%slot-open? sl)) (not (u8vector? buf)))
                      -1
                      (let vlp ((i 0))
                        (if (##fx>= i count)
                          (let ((rc (fill-fn (:- buf :u8vector) (:- base-off :fixnum) bpb bids-s32 bids-off count zero-u8)))
                            (if (and (fixnum? rc) (##fx= rc 0) (%slot-open? sl)) 0 -1))
                          (let ((bid (s32vector-ref bids-s32 (##fx+ bids-off i))))
                            (if (or (##fx< bid 0) (> (+ base-off (* (+ bid 1) bpb)) sz))
                              -1
                              (vlp (##fx+ i 1)))))))))
                :fixnum))))))))

;; Borrow-guarded zero-copy direct-from-slab read (`0` `sl.mu` locks, UAF-free against
;; `still-arena-close` drain). Invokes `(read-fn backing-u8 base-off bpb bids-s32 bids-off count)`.
;; Returns result of `read-fn` (or `-2` for file-backed arenas, `-1` on closed/bounds fault).
(def (still-arena-borrow-read-u8!
       base-addr (bpb : :fixnum)
       (bids-s32 : :s32vector) (bids-off : :fixnum)
       (count : :fixnum) (read-fn : :procedure))
  (cond
    ((fx= count 0) 0)
    ((or (fx< count 0) (fx<= bpb 0) (fx< bids-off 0)
         (fx> (fx+ bids-off count) (s32vector-length bids-s32)))
     -1)
    (else
     (let-values (((sl base-off) (%lookup-addr base-addr)))
       (cond
         ((not sl) -1)
         ((not (eq? (arena-slot-kind sl) 'mem)) -2)
         (else
          (let ((sz (arena-slot-size sl)))
            (with-arena-borrow sl -1
              (let ((buf (arena-slot-buf sl)))
                (if (or (not (%slot-open? sl)) (not (u8vector? buf)))
                  -1
                  (let vlp ((i 0))
                    (if (##fx>= i count)
                      (read-fn (:- buf :u8vector) (:- base-off :fixnum) bpb bids-s32 bids-off count)
                      (let ((bid (s32vector-ref bids-s32 (##fx+ bids-off i))))
                        (if (or (##fx< bid 0) (> (+ base-off (* (+ bid 1) bpb)) sz))
                          -1
                          (vlp (##fx+ i 1))))))))))))))))

;; Address-to-address copy with ordered two-lock unwind-protect and post-lock closed recheck.
;; Returns `1` on success, `0` on failure.
(def (still-arena-memcpy-addr dst src len) => :fixnum
  (if (or (not (integer? dst)) (not (integer? src)) (not (integer? len))
          (<= dst 0) (<= src 0) (< len 0))
    0
    (let-values (((dsl doff) (%lookup-addr dst))
                 ((ssl soff) (%lookup-addr src)))
      (if (or (not dsl) (not ssl)
              (> (+ doff len) (arena-slot-size dsl))
              (> (+ soff len) (arena-slot-size ssl)))
        0
        (cond
          ((= len 0)
           (if (and (%slot-open? dsl) (%slot-open? ssl)) 1 0))
          ((and (eq? (arena-slot-kind dsl) 'mem) (eq? (arena-slot-kind ssl) 'mem))
           (if (eq? dsl ssl)
             (:- (with-mutex-lock (arena-slot-mu dsl)
                   (if (not (%slot-open? dsl))
                     0
                     (let ((b (arena-slot-buf dsl)))
                       (subu8vector-move! b soff (+ soff len) b doff)
                       1)))
                 :fixnum)
             (let* ((a (if (fx< (arena-slot-id dsl) (arena-slot-id ssl)) dsl ssl))
                    (b (if (eq? a dsl) ssl dsl)))
               (:- (with-two-mutex-locks (arena-slot-mu a) (arena-slot-mu b)
                     (if (and (%slot-open? dsl) (%slot-open? ssl))
                       (begin
                         (subu8vector-move! (arena-slot-buf ssl) soff (+ soff len)
                                            (arena-slot-buf dsl) doff)
                         1)
                       0))
                   :fixnum))))
          (else
           (let ((tmp (make-u8vector len 0)))
             (if (and (fx= (still-arena-copy-u8 src 0 tmp 0 len 1) 1)
                      (fx= (still-arena-copy-u8 dst 0 tmp 0 len 0) 1))
               1
               0))))))))

;; ADR-0203 Tracked CLOS-MOP Prototype & Regime Specialization (`REQ-SASR-5` / M39e).
(.def (StillArenaEngine. self [AlgorithmEngineBase.])
  feature-name: 'still-arena-ops
  implementation-name: 'pure-scheme-still-arena-ops
  zero-ffi?: #t
  zero-ulp-exact?: #t
  max-arena-bytes: +arena-max-bytes+
  page-bytes: +arena-page-bytes+)

(def (%arena-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype StillArenaEngine.)) ctx)
  (qualifier contract-and)
  (let ((req-bytes (%arena-ctx-get ctx 'arena-bytes 16384))
        (open?     (%arena-ctx-get ctx 'arena-open? #t))
        (fenced?   (%arena-ctx-get ctx 'unwind-protected? #t)))
    (and (integer? req-bytes) (> req-bytes 0) (<= req-bytes +arena-max-bytes+)
         (boolean? open?) open?
         (boolean? fenced?) fenced?)))

(defmethod/tracked (engine-capabilities (eng (prototype StillArenaEngine.)))
  (qualifier policy-append)
  '(exact-once-cas-arena-close
    unwind-protected-mutex-and-flock
    bounded-synthetic-address-isolation
    cross-process-flocked-file-arena
    zero-ffi-still-heap-arena))

(defmethod/tracked (engine-specialize (eng (prototype StillArenaEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . still-heap-zero-syscall-arena)
    (exact-once-close? . #t)
    (max-arena-bytes . #xFFFFC000)))

(defmethod/tracked (engine-specialize (eng (prototype StillArenaEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . still-heap-zero-syscall-arena)
    (exact-once-close? . #t)
    (max-arena-bytes . #xFFFFC000)))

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
      (if (fx= (still-arena-memcpy-addr dst src len) 1) 0 -1))))
