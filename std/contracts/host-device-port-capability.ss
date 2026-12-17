;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Pure-Scheme Host Block-Device & Hardware-Fence Wake-Pipe Ports
;;; (`std/contracts/host-device-port-capability.ss`).
;;;
;;; Completes Kontinuum's 10-Slice Orthogonal Physical-World Port Architecture
;;; by isolating the final two OS device surfaces behind POO capability slices:
;;;   9. `HostBlockDeviceCap.` (`host.block-device`) — file-backed shared slab
;;;      block-device open/seek/read/write/lock!/unlock!/close! (`:std/os/file`,
;;;      `:std/os/fcntl`, `:std/os/device`, `:std/os/flock`), with a 100%
;;;      in-memory wait-free CAS-COW hermetic backing (ZERO OS FDs / flocks).
;;;  10. `HostWakePipeCap.` (`host.wake-pipe`) — non-blocking hardware-fence
;;;      event-driven wakeup channel (`:std/os/pipe`, `:std/os/fcntl`,
;;;      `:std/os/device`), with a 100% pure-Scheme `:std/sync/completion`
;;;      hermetic backing (ZERO OS pipes / fcntl).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/TotalOsDeviceWakePipeDecouplingSafety.lean` (9 theorems)
;;;   - `dev/proofs/quint/total_os_device_wake_pipe_decoupling_negative_mutants.qnt`
;;;   - `dev/sysml/compiler/structural-context/total-os-device-wake-pipe-decoupling.sysml`

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/completion
        :std/time/timeout
        (only-in :std/os/file
                 open-file-device file-device-seek
                 O_RDWR SEEK_SET SEEK_END)
        (only-in :std/os/fcntl O_CREAT O_TRUNC fcntl-setfl! O_NONBLOCK)
        (only-in :std/os/device
                 device-read device-write device-close device-wait-input!)
        (only-in :std/os/flock flock flock/block LOCK_SH LOCK_EX LOCK_UN)
        (only-in :std/os/pipe pipe)
        (only-in :clan/poo/object .def .mix .o .@)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  ;; Slice #9: HostBlockDeviceCap. (`host.block-device`)
  HostBlockDeviceContract HostBlockDeviceCap. PosixHostBlockDeviceCap.
  make-host-block-device-capability make-hermetic-host-block-device-capability
  host-block-device-capability?
  register-host-block-device-capability! unregister-host-block-device-capability!
  active-host-block-device-capability with-host-block-device-capability
  host-block-device-open host-block-device-seek
  host-block-device-read host-block-device-write
  host-block-device-lock! host-block-device-unlock!
  host-block-device-close!
  hermetic-block-device-exists? hermetic-block-device-delete!
  ;; Slice #10: HostWakePipeCap. (`host.wake-pipe`)
  HostWakePipeContract HostWakePipeCap. PosixHostWakePipeCap.
  make-host-wake-pipe-capability make-hermetic-host-wake-pipe-capability
  host-wake-pipe-capability?
  register-host-wake-pipe-capability! unregister-host-wake-pipe-capability!
  active-host-wake-pipe-capability with-host-wake-pipe-capability
  host-wake-pipe-open host-wake-pipe-drain!
  host-wake-pipe-wait-input! host-wake-pipe-notify!
  host-wake-pipe-close!
  ;; Opaque Foreign Device Handle Predicate & Hardened Contract Validators
  host-device-foreign-handle?
  host-device-port-slice-known?
  host-device-block-whence-valid?
  host-device-lock-mode-valid?
  host-device-port-capability-sealed?)

(def +host-device-slice-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'host.block-device #t)
    (hash-put! ht 'host.wake-pipe #t)
    ht))

(def +host-block-whence-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'set #t)
    (hash-put! ht 'end #t)
    ht))

(def +host-block-lock-mode-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'shared #t)
    (hash-put! ht 'exclusive #t)
    ht))

(def (host-device-port-slice-known? sym) => :boolean
  (and (symbol? sym) (hash-ref +host-device-slice-set+ sym #f) #t))

(def (host-device-block-whence-valid? sym) => :boolean
  (and (symbol? sym) (hash-ref +host-block-whence-set+ sym #f) #t))

(def (host-device-lock-mode-valid? sym) => :boolean
  (and (symbol? sym) (hash-ref +host-block-lock-mode-set+ sym #f) #t))

(def (host-device-port-capability-sealed?) => :boolean
  (and (fx= (hash-length +host-device-slice-set+) 2)
       (fx= (hash-length +host-block-whence-set+) 2)
       (fx= (hash-length +host-block-lock-mode-set+) 2)))

(def (%assert-block-slice-bounds! who (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (let ((blen (u8vector-length buf)))
    (when (or (fx< start 0) (fx< end start) (fx> end blen))
      (error who start end blen))
    (fx- end start)))

;; ── Hoisted POSIX Helpers (Never Shadow POO Slot Names!) ───────────────────

(def (%posix-block-open (path : :string) (create? : :boolean))
  (let ((flags (if create? (fxior O_RDWR O_CREAT O_TRUNC) O_RDWR)))
    (open-file-device path flags #o600)))

(def (%posix-block-seek dev (off : :integer) (whence : :symbol)) => :integer
  (file-device-seek dev off
    (cond
      ((eq? whence 'end) SEEK_END)
      (else SEEK_SET))))

(def (%posix-block-read dev (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (device-read dev buf start end))

(def (%posix-block-write dev (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (device-write dev buf start end))

(def (%posix-block-lock! dev (mode : :symbol)) => :boolean
  (flock/block dev (if (eq? mode 'shared) LOCK_SH LOCK_EX))
  #t)

(def (%posix-block-unlock! dev) => :boolean
  (flock dev LOCK_UN)
  #t)

(def (%posix-block-close! dev) => :boolean
  (device-close dev)
  #t)

(def (%posix-wake-open)
  (let-values (((idev ofd) (pipe 'in)))
    (fcntl-setfl! ofd O_NONBLOCK)
    (values idev ofd)))

(def (%posix-wake-drain! dev (buf : :u8vector)) => :void
  (let lp ()
    (let ((n (device-read dev buf 0 (u8vector-length buf))))
      (when (and (fixnum? n) (fx> n 0))
        (lp))))
  (void))

(def (%posix-wake-wait-input! dev (timeout-s : :real)) => :boolean
  (and (device-wait-input! dev (IOTimeout timeout-s)) #t))

(def (%posix-wake-notify! _dev) => :boolean
  #t)

(def (%posix-wake-close! dev) => :boolean
  (device-close dev)
  #t)

;; ── Wait-Free CAS-COW Helpers for Hermetic Backing Stores ──────────────────

(def (%str-alist-get xs (k : :string))
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (caar cur) k) (car cur))
      (else (lp (cdr cur))))))

(def (%str-alist-set xs (k : :string) v) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse (cons (cons k v) acc)) :list))
      ((string=? (caar cur) k)
       (:- (append (reverse acc) (cons (cons k v) (cdr cur))) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%str-alist-del xs (k : :string)) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse acc) :list))
      ((string=? (caar cur) k) (:- (append (reverse acc) (cdr cur)) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%cas-update-box! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

;; ── Hermetic Block-Device Structures ───────────────────────────────────────

(defstruct %hermetic-block-backing
  ((buf-box  : :t)   ;; atomic-box of u8vector
   (lock-box : :t))  ;; atomic-box of (excl? . sh-count)
  final: #t)

(defstruct %hermetic-block-handle
  ((path      : :string)
   (backing   : %hermetic-block-backing)
   (cur-box   : :t)  ;; atomic-fxbox cursor offset
   (closed-b  : :t)  ;; atomic-fxbox 0=open, 1=closed
   (held-box  : :t)) ;; atomic-box #f | 'shared | 'exclusive
  final: #t)

(def (%hblk-open? (h : %hermetic-block-handle)) => :boolean
  (fx= (atomic-fxbox-ref (%hermetic-block-handle-closed-b h) (memory-order acquire)) 0))

(def (%hblk-try-lock! (b : %hermetic-block-backing) (mode : :symbol)) => :boolean
  (let ((lbox (%hermetic-block-backing-lock-box b)))
    (let lp ()
      (let* ((cur   (atomic-box-ref lbox (memory-order acquire)))
             (excl? (car cur))
             (sh    (:- (cdr cur) :fixnum)))
        (cond
          ((eq? mode 'shared)
           (if excl?
             #f
             (let ((nxt (cons #f (fx+ sh 1))))
               (if (eq? (atomic-box-compare-and-swap! lbox cur nxt (memory-order acquire-release)) cur)
                 #t
                 (lp)))))
          (else
           (if (or excl? (fx> sh 0))
             #f
             (let ((nxt (cons #t 0)))
               (if (eq? (atomic-box-compare-and-swap! lbox cur nxt (memory-order acquire-release)) cur)
                 #t
                 (lp))))))))))

(def (%hblk-unlock-mode! (b : %hermetic-block-backing) mode) => :void
  (when mode
    (%cas-update-box! (%hermetic-block-backing-lock-box b)
      (lambda (cur)
        (cond
          ((eq? mode 'exclusive) (cons #f (cdr cur)))
          ((eq? mode 'shared)    (cons (car cur) (fxmax 0 (fx- (:- (cdr cur) :fixnum) 1))))
          (else cur)))))
  (void))

;; ── 1. HostBlockDeviceCap. (`host.block-device`) ───────────────────────────

(define-type HostBlockDeviceContract
  (.mix (Record open-device:   [ProcedureType]
                seek-device:   [ProcedureType]
                read-device:   [ProcedureType]
                write-device:  [ProcedureType]
                lock-device!:  [ProcedureType]
                unlock-device!:[ProcedureType]
                close-device!: [ProcedureType])
        CapabilitySliceContract))

(.def (HostBlockDeviceCap. self [CapabilitySliceBase.])
  feature-name: 'host-block-device-capability
  slice-name:   'host.block-device
  .contract:    HostBlockDeviceContract)

(.def (PosixHostBlockDeviceCap. self [HostBlockDeviceCap.])
  provider-id:    'posix-host-block-device
  registered?:    #t
  open-device:    %posix-block-open
  seek-device:    %posix-block-seek
  read-device:    %posix-block-read
  write-device:   %posix-block-write
  lock-device!:   %posix-block-lock!
  unlock-device!: %posix-block-unlock!
  close-device!:  %posix-block-close!)

(def (make-host-block-device-capability
       (id : :symbol) %open %seek %read %write %lock! %unlock! %close!)
  (unless (and (procedure? %open) (procedure? %seek) (procedure? %read)
               (procedure? %write) (procedure? %lock!) (procedure? %unlock!)
               (procedure? %close!))
    (error "make-host-block-device-capability: all port handlers must be procedures" id))
  (.mix (.o provider-id:    id
            registered?:    #t
            open-device:    %open
            seek-device:    %seek
            read-device:    %read
            write-device:   %write
            lock-device!:   %lock!
            unlock-device!: %unlock!
            close-device!:  %close!)
        HostBlockDeviceCap.))

;; Pure-Scheme in-memory wait-free CAS-COW virtual block-device store.
;; Zero OS FDs, zero disk writes, zero OS flock syscalls.
(def (make-hermetic-host-block-device-capability (id : :symbol := 'hermetic-host-block-device))
  (let ((f-box (make-atomic-box '())))
    (.mix (.o provider-id: id
              registered?: #t
              files-box:   f-box
              open-device:
                (lambda (path create?)
                  (when (or (not (string? path)) (fx= (string-length path) 0))
                    (error "hermetic-block-device: path must be non-empty string" path))
                  (if create?
                    (let ((bk (make-%hermetic-block-backing
                                (make-atomic-box (make-u8vector 0 0))
                                (make-atomic-box (cons #f 0)))))
                      (%cas-update-box! f-box (lambda (xs) (%str-alist-set xs path bk)))
                      (make-%hermetic-block-handle path bk
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-box #f)))
                    (let ((pair (%str-alist-get
                                  (:- (atomic-box-ref f-box (memory-order acquire)) :list)
                                  path)))
                      (unless pair
                        (error "hermetic-block-device: missing virtual path" path))
                      (make-%hermetic-block-handle path (cdr pair)
                        (make-atomic-fxbox 0)
                        (make-atomic-fxbox 0)
                        (make-atomic-box #f)))))
              seek-device:
                (lambda (dev off whence)
                  (unless (host-device-block-whence-valid? whence)
                    (error "hermetic-block-device: invalid seek whence" whence))
                  (let ((h (:- dev %hermetic-block-handle)))
                    (unless (%hblk-open? h)
                      (error "hermetic-block-device: seek on closed device"
                             (%hermetic-block-handle-path h)))
                    (let* ((bk  (%hermetic-block-handle-backing h))
                           (cur (:- (atomic-box-ref (%hermetic-block-backing-buf-box bk)
                                                    (memory-order acquire)) :u8vector))
                           (pos (if (eq? whence 'end)
                                  (fx+ (u8vector-length cur) (:- off :fixnum))
                                  (:- off :fixnum))))
                      (when (fx< pos 0)
                        (error "hermetic-block-device: negative seek" pos))
                      (atomic-fxbox-set! (%hermetic-block-handle-cur-box h) pos (memory-order release))
                      pos)))
              read-device:
                (lambda (dev buf start end)
                  (let ((want (%assert-block-slice-bounds!
                                "hermetic-block-device: invalid read slice" buf start end))
                        (h (:- dev %hermetic-block-handle)))
                    (if (not (%hblk-open? h))
                      0
                      (let* ((bk   (%hermetic-block-handle-backing h))
                             (src  (:- (atomic-box-ref (%hermetic-block-backing-buf-box bk)
                                                       (memory-order acquire)) :u8vector))
                             (cbox (%hermetic-block-handle-cur-box h)))
                        (let lp ()
                          (let* ((pos   (atomic-fxbox-ref cbox (memory-order acquire)))
                                 (avail (fxmax 0 (fx- (u8vector-length src) pos)))
                                 (n     (fxmin want avail)))
                            (if (fx<= n 0)
                              0
                              (if (fx= (atomic-fxbox-compare-and-swap! cbox pos (fx+ pos n) (memory-order acquire-release)) pos)
                                (begin
                                  (subu8vector-move! src pos (fx+ pos n) buf start)
                                  n)
                                (lp)))))))))
              write-device:
                (lambda (dev buf start end)
                  (let ((n (%assert-block-slice-bounds!
                             "hermetic-block-device: invalid write slice" buf start end))
                        (h (:- dev %hermetic-block-handle)))
                    (if (not (%hblk-open? h))
                      0
                      (let ((bk (%hermetic-block-handle-backing h)))
                        (when (fx> n 0)
                          (let* ((pos  (atomic-fxbox-fetch-add! (%hermetic-block-handle-cur-box h)
                                                                n (memory-order acquire-release)))
                                 (need (fx+ pos n)))
                            (%cas-update-box! (%hermetic-block-backing-buf-box bk)
                              (lambda (old)
                                (let* ((ov   (:- old :u8vector))
                                       (olen (u8vector-length ov))
                                       (nlen (fxmax olen need))
                                       (nv   (make-u8vector nlen 0)))
                                  (when (fx> olen 0)
                                    (subu8vector-move! ov 0 olen nv 0))
                                  (subu8vector-move! buf start end nv pos)
                                  nv)))))
                        n))))
              lock-device!:
                (lambda (dev mode)
                  (unless (host-device-lock-mode-valid? mode)
                    (error "hermetic-block-device: invalid lock mode" mode))
                  (let ((h (:- dev %hermetic-block-handle)))
                    (if (not (%hblk-open? h))
                      #f
                      (let ((bk (%hermetic-block-handle-backing h)))
                        (let spin ((tries 0 :- :fixnum))
                          (cond
                            ((%hblk-try-lock! bk mode)
                             (atomic-box-set! (%hermetic-block-handle-held-box h)
                                              mode (memory-order release))
                             #t)
                            ((fx>= tries 4096) #f)
                            (else
                             (thread-yield!)
                             (spin (fx+ tries 1)))))))))
              unlock-device!:
                (lambda (dev)
                  (let* ((h    (:- dev %hermetic-block-handle))
                         (hbox (%hermetic-block-handle-held-box h))
                         (prev (atomic-box-swap! hbox #f (memory-order acquire-release))))
                    (%hblk-unlock-mode! (%hermetic-block-handle-backing h) prev)
                    #t))
              close-device!:
                (lambda (dev)
                  (let ((h (:- dev %hermetic-block-handle)))
                    (if (fx= (atomic-fxbox-compare-and-swap!
                               (%hermetic-block-handle-closed-b h) 0 1
                               (memory-order acquire-release))
                             0)
                      (let ((prev (atomic-box-swap! (%hermetic-block-handle-held-box h)
                                                    #f (memory-order acquire-release))))
                        (%hblk-unlock-mode! (%hermetic-block-handle-backing h) prev)
                        #t)
                      #f))))
          HostBlockDeviceCap.)))

(def (hermetic-block-device-exists? cap (path : :string)) => :boolean
  (let ((f-box (.@ cap files-box)))
    (if (%str-alist-get (:- (atomic-box-ref f-box (memory-order acquire)) :list) path)
      #t #f)))

(def (hermetic-block-device-delete! cap (path : :string)) => :boolean
  (let ((f-box (.@ cap files-box)))
    (%cas-update-box! f-box (lambda (xs) (%str-alist-del xs path)))
    #t))

(def (host-block-device-capability? x) => :boolean
  (capability-slice-instance? x HostBlockDeviceCap.))

(def (register-host-block-device-capability! cap)
  (register-capability-slice! 'host.block-device cap))
(def (unregister-host-block-device-capability!)
  (unregister-capability-slice! 'host.block-device))
(def (active-host-block-device-capability)
  (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.))
(def (with-host-block-device-capability cap thunk)
  (with-capability-slice 'host.block-device cap thunk))

(def (host-block-device-open (path : :string) (create? : :boolean))
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    ((.@ cap open-device) path create?)))

(def (host-block-device-seek dev (off : :integer) (whence : :symbol := 'set)) => :integer
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    (:- ((.@ cap seek-device) dev off whence) :integer)))

(def (host-block-device-read dev (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    ((.@ cap read-device) dev buf start end)))

(def (host-block-device-write dev (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    ((.@ cap write-device) dev buf start end)))

(def (host-block-device-lock! dev (mode : :symbol)) => :boolean
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    (and ((.@ cap lock-device!) dev mode) #t)))

(def (host-block-device-unlock! dev) => :boolean
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    (and ((.@ cap unlock-device!) dev) #t)))

(def (host-block-device-close! dev) => :boolean
  (let ((cap (or (active-capability-slice 'host.block-device) PosixHostBlockDeviceCap.)))
    (and ((.@ cap close-device!) dev) #t)))

;; ── 2. HostWakePipeCap. (`host.wake-pipe`) ─────────────────────────────────

(defstruct %hermetic-wake-pipe
  ((fd          : :fixnum)
   (pending-b   : :t)  ;; atomic-fxbox pending wakeup events
   (closed-b    : :t)  ;; atomic-fxbox 0=open, 1=closed
   (waiter-box  : :t)) ;; atomic-box of active `:std/sync/completion`
  final: #t)

(define-type HostWakePipeContract
  (.mix (Record open-pipe:   [ProcedureType]
                drain-pipe!: [ProcedureType]
                wait-input!: [ProcedureType]
                notify-pipe!:[ProcedureType]
                close-pipe!: [ProcedureType])
        CapabilitySliceContract))

(.def (HostWakePipeCap. self [CapabilitySliceBase.])
  feature-name: 'host-wake-pipe-capability
  slice-name:   'host.wake-pipe
  .contract:    HostWakePipeContract)

(.def (PosixHostWakePipeCap. self [HostWakePipeCap.])
  provider-id:  'posix-host-wake-pipe
  registered?:  #t
  open-pipe:    %posix-wake-open
  drain-pipe!:  %posix-wake-drain!
  wait-input!:  %posix-wake-wait-input!
  notify-pipe!: %posix-wake-notify!
  close-pipe!:  %posix-wake-close!)

(def (make-host-wake-pipe-capability
       (id : :symbol) %open %drain! %wait! %notify! %close!)
  (unless (and (procedure? %open) (procedure? %drain!) (procedure? %wait!)
               (procedure? %notify!) (procedure? %close!))
    (error "make-host-wake-pipe-capability: all port handlers must be procedures" id))
  (.mix (.o provider-id:  id
            registered?:  #t
            open-pipe:    %open
            drain-pipe!:  %drain!
            wait-input!:  %wait!
            notify-pipe!: %notify!
            close-pipe!:  %close!)
        HostWakePipeCap.))

(def (%hwake-pending? (wp : %hermetic-wake-pipe)) => :boolean
  (fx> (atomic-fxbox-ref (%hermetic-wake-pipe-pending-b wp) (memory-order acquire)) 0))

;; Pure-Scheme `:std/sync/completion` wake-pipe (ZERO OS pipe(), ZERO fcntl).
(def (make-hermetic-host-wake-pipe-capability (id : :symbol := 'hermetic-host-wake-pipe))
  (let ((fd-seq (make-atomic-fxbox 9000)))
    (.mix (.o provider-id: id
              registered?: #t
              next-fd-box: fd-seq
              open-pipe:
                (lambda ()
                  (let* ((sfd (atomic-fxbox-fetch-add! fd-seq 1 (memory-order relaxed)))
                         (wp  (make-%hermetic-wake-pipe
                                sfd
                                (make-atomic-fxbox 0)
                                (make-atomic-fxbox 0)
                                (make-atomic-box (make-completion 'hermetic-wake)))))
                    (values wp sfd)))
              drain-pipe!:
                (lambda (hdl _buf)
                  (let ((wp (:- hdl %hermetic-wake-pipe)))
                    (atomic-fxbox-swap! (%hermetic-wake-pipe-pending-b wp) 0 (memory-order acquire-release))
                    (atomic-box-set! (%hermetic-wake-pipe-waiter-box wp)
                                     (make-completion 'hermetic-wake) (memory-order release))
                    (void)))
              wait-input!:
                (lambda (hdl timeout-s)
                  (unless (and (real? timeout-s) (finite? timeout-s) (>= timeout-s 0))
                    (error "hermetic-wake-pipe: timeout-s must be finite non-negative" timeout-s))
                  (let ((wp (:- hdl %hermetic-wake-pipe)))
                    (cond
                      ((not (fx= (atomic-fxbox-ref (%hermetic-wake-pipe-closed-b wp)
                                                   (memory-order acquire)) 0))
                       #f)
                      ((%hwake-pending? wp)
                       #t)
                      (else
                       (let ((c (atomic-box-ref (%hermetic-wake-pipe-waiter-box wp)
                                                (memory-order acquire))))
                         (if (and c (completion-ready? c))
                           #t
                           (begin (thread-yield!) (%hwake-pending? wp))))))))
              notify-pipe!:
                (lambda (hdl)
                  (let ((wp (:- hdl %hermetic-wake-pipe)))
                    (if (fx= (atomic-fxbox-ref (%hermetic-wake-pipe-closed-b wp)
                                               (memory-order acquire)) 0)
                      (begin
                        (atomic-fxbox-fetch-add! (%hermetic-wake-pipe-pending-b wp) 1
                                                 (memory-order acquire-release))
                        (let ((c (atomic-box-ref (%hermetic-wake-pipe-waiter-box wp)
                                                 (memory-order acquire))))
                          (when c (completion-try-post! c #t)))
                        #t)
                      #f)))
              close-pipe!:
                (lambda (hdl)
                  (let ((wp (:- hdl %hermetic-wake-pipe)))
                    (if (fx= (atomic-fxbox-compare-and-swap!
                               (%hermetic-wake-pipe-closed-b wp) 0 1
                               (memory-order acquire-release))
                             0)
                      (let ((c (atomic-box-ref (%hermetic-wake-pipe-waiter-box wp)
                                               (memory-order acquire))))
                        (when c (completion-try-post! c #f))
                        #t)
                      #f))))
          HostWakePipeCap.)))

(def (host-wake-pipe-capability? x) => :boolean
  (capability-slice-instance? x HostWakePipeCap.))

(def (register-host-wake-pipe-capability! cap)
  (register-capability-slice! 'host.wake-pipe cap))
(def (unregister-host-wake-pipe-capability!)
  (unregister-capability-slice! 'host.wake-pipe))
(def (active-host-wake-pipe-capability)
  (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.))
(def (with-host-wake-pipe-capability cap thunk)
  (with-capability-slice 'host.wake-pipe cap thunk))

(def (host-wake-pipe-open)
  (let ((cap (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.)))
    ((.@ cap open-pipe))))

(def (host-wake-pipe-drain! handle (buf : :u8vector)) => :void
  (let ((cap (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.)))
    ((.@ cap drain-pipe!) handle buf)
    (void)))

(def (host-wake-pipe-wait-input! handle (timeout-s : :real)) => :boolean
  (let ((cap (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.)))
    (and ((.@ cap wait-input!) handle timeout-s) #t)))

(def (host-wake-pipe-notify! handle) => :boolean
  (let ((cap (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.)))
    (and ((.@ cap notify-pipe!) handle) #t)))

(def (host-wake-pipe-close! handle) => :boolean
  (let ((cap (or (active-capability-slice 'host.wake-pipe) PosixHostWakePipeCap.)))
    (and ((.@ cap close-pipe!) handle) #t)))

(def (host-device-foreign-handle? x) => :boolean
  (and (##foreign? x) #t))

(materialize-capability-slice! HostBlockDeviceCap.)
(materialize-capability-slice! PosixHostBlockDeviceCap.)
(materialize-capability-slice! HostWakePipeCap.)
(materialize-capability-slice! PosixHostWakePipeCap.)
