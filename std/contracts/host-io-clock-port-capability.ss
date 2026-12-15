;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host Clock, Filesystem Storage & Network Transport Port
;;; (`std/contracts/host-io-clock-port-capability.ss`).
;;;
;;; Completes Kontinuum's 7-Slice Orthogonal Physical-World Port Architecture
;;; alongside `BlindGpuDeviceCap.` (`device.blind-gpu`) and
;;; `host-os-port-capability.ss` (`host.env`, `host.process`, `host.telemetry`):
;;;   5. `HostClockCap.`     (`host.clock`)     — monotonic/epoch wall & CPU time
;;;   6. `HostStorageCap.`   (`host.storage`)   — filesystem reads, writes,
;;;                                               atomic rename, delete & dirs
;;;   7. `HostTransportCap.` (`host.transport`) — TCP client/server & HTTP client
;;;
;;; This module is the SOLE production module across all 8 pure-Scheme planes
;;; permitted to invoke physical clock, filesystem I/O, or TCP/HTTP primitives.
;;; Proven in `dev/proofs/lean/PhysicalIoClockPortDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        :std/io
        (only-in :std/error Timeout?)
        (only-in :std/os/flock open-output-file/lock flock LOCK_UN)
        (only-in :std/os/device device-close)
        (only-in :std/misc/ports
                 read-file-string
                 read-file-u8vector
                 read-file-lines
                 write-file-u8vector)
        (only-in :std/net/http/client
                 http-get
                 http-post
                 Request-status
                 Request-content
                 Request-headers)
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  ;; Contracts & Prototypes
  HostClockContract     HostClockCap.     GambitHostClockCap.
  HostStorageContract   HostStorageCap.   PosixHostStorageCap.
  HostTransportContract HostTransportCap. PosixHostTransportCap.
  ;; Constructors & Predicates
  make-host-clock-capability
  make-virtual-host-clock-capability
  virtual-host-clock-advance!
  host-clock-capability?
  make-host-storage-capability
  make-hermetic-host-storage-capability
  host-storage-capability?
  make-host-transport-capability
  make-hermetic-host-transport-capability
  host-transport-capability?
  ;; Wait-Free Registry & LIFO Scoped Override Facade
  register-host-clock-capability!
  unregister-host-clock-capability!
  active-host-clock-capability
  with-host-clock-capability
  register-host-storage-capability!
  unregister-host-storage-capability!
  active-host-storage-capability
  with-host-storage-capability
  register-host-transport-capability!
  unregister-host-transport-capability!
  active-host-transport-capability
  with-host-transport-capability
  ;; Host Clock Operations (`host.clock`)
  host-clock-now-s
  host-clock-now-ms
  host-clock-now-epoch-s
  host-clock-cpu-s
  ;; Host Storage Operations (`host.storage`)
  host-storage-call-with-input-file
  host-storage-call-with-output-file
  host-storage-open-input-file
  host-storage-open-output-file
  host-storage-open-file
  host-storage-read-file-string
  host-storage-read-file-u8vector
  host-storage-read-file-lines
  host-storage-write-file-u8vector
  host-storage-file-exists?
  host-storage-file-info
  host-file-info-type
  host-file-info-size
  host-file-info-mtime-s
  host-storage-file-size
  host-storage-file-type
  host-storage-delete-file
  host-storage-rename-file
  host-storage-create-directory
  host-storage-create-directory*
  host-storage-directory-files
  host-storage-copy-file
  host-storage-set-mtime-s!
  host-storage-try-acquire-lock!
  host-storage-release-lock!
  host-storage-path-expand
  host-storage-path-normalize
  ;; Host Transport Operations (`host.transport`)
  host-transport-open-tcp-client
  host-transport-open-tcp-server
  host-transport-tcp-connect
  host-transport-tcp-listen
  host-transport-http-get
  host-transport-http-post
  make-hermetic-http-client-response
  hermetic-http-client-response?
  host-http-client-response-status
  host-http-client-response-content
  host-http-client-response-headers
  host-http-client-response-text host-io-clock-port-fault-count reset-host-io-clock-port-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))
(def *host-io-clock-port-fault-count* (make-atomic-fxbox 0)) (def (host-io-clock-port-fault-count) => :fixnum (atomic-fxbox-ref *host-io-clock-port-fault-count* (memory-order acquire)))
(def (reset-host-io-clock-port-fault-count!) => :void (atomic-fxbox-set! *host-io-clock-port-fault-count* 0 (memory-order release)) (void)) (def (%host-io-clock-port-record-fault! _e) (atomic-fxbox-fetch-add! *host-io-clock-port-fault-count* 1 (memory-order relaxed)) (void))

;; ── 1. HostClockCap. (`host.clock`) ────────────────────────────────────────

(define-type HostClockContract
  (.mix (Record now-s:  [ProcedureType]
                cpu-s:  [ProcedureType])
        CapabilitySliceContract))

(.def (HostClockCap. self [CapabilitySliceBase.])
  feature-name: 'host-clock-capability
  slice-name:   'host.clock
  .contract:    HostClockContract)

(.def (GambitHostClockCap. self [HostClockCap.])
  provider-id: 'gambit-host-clock
  registered?: #t
  now-s:       (lambda () (:- (##current-time-point) :flonum))
  cpu-s:       (lambda () (:- (exact->inexact (cpu-time)) :flonum)))

(def (make-host-clock-capability (id : :symbol) %now-s (%cpu-s (lambda () 0.0)))
  (.mix (.o provider-id: id
            registered?: #t
            now-s:       %now-s
            cpu-s:       %cpu-s)
        HostClockCap.))

(def (%virtual-clock-step! box-s (delta-s : :flonum)) => :flonum
  (let ((d (if (fl>= delta-s 0.0) delta-s 0.0)))
    (let lp ()
      => :flonum
      (let* ((cur (:- (atomic-box-ref box-s (memory-order acquire)) :flonum))
             (nxt (fl+ cur d)))
        (if (eq? (atomic-box-compare-and-swap! box-s cur nxt (memory-order acquire-release)) cur)
          nxt
          (lp))))))

(def (make-virtual-host-clock-capability (start-s : :flonum := 1000.0)
                                         (auto-step-s : :flonum := 0.0))
  (let ((cur-box (make-atomic-box (if (fl>= start-s 0.0) start-s 0.0)))
        (step    (if (fl>= auto-step-s 0.0) auto-step-s 0.0)))
    (.mix (.o provider-id: 'virtual-host-clock
              registered?: #t
              clock-box:   cur-box
              now-s:       (lambda ()
                             (if (fl> step 0.0)
                               (%virtual-clock-step! cur-box step)
                               (:- (atomic-box-ref cur-box (memory-order acquire)) :flonum)))
              cpu-s:       (lambda ()
                             (:- (atomic-box-ref cur-box (memory-order acquire)) :flonum)))
          HostClockCap.)))

(def (virtual-host-clock-advance! cap (delta-s : :flonum)) => :flonum
  (%virtual-clock-step! (.@ cap clock-box) delta-s))

(def (host-clock-capability? x) => :boolean
  (capability-slice-instance? x HostClockCap.))

(def (register-host-clock-capability! cap)  (register-capability-slice! 'host.clock cap))
(def (unregister-host-clock-capability!)    (unregister-capability-slice! 'host.clock))
(def (active-host-clock-capability)         (or (active-capability-slice 'host.clock) GambitHostClockCap.))
(def (with-host-clock-capability cap thunk) (with-capability-slice 'host.clock cap thunk))

(def (host-clock-now-s) => :flonum
  (let* ((cap (or (active-capability-slice 'host.clock) GambitHostClockCap.))
         (v   ((.@ cap now-s))))
    (if (flonum? v) (:- v :flonum) (:- (exact->inexact v) :flonum))))

(def (host-clock-now-ms) => :integer
  (:- (inexact->exact (floor (fl* (host-clock-now-s) 1000.0))) :integer))

(def (host-clock-now-epoch-s) => :integer
  (:- (inexact->exact (floor (host-clock-now-s))) :integer))

(def (host-clock-cpu-s) => :flonum
  (let* ((cap (or (active-capability-slice 'host.clock) GambitHostClockCap.))
         (v   ((.@ cap cpu-s))))
    (if (flonum? v) (:- v :flonum) (:- (exact->inexact v) :flonum))))

;; ── 2. HostStorageCap. (`host.storage`) ────────────────────────────────────

(define-type HostStorageContract
  (.mix (Record call-with-input-file:  [ProcedureType]
                call-with-output-file: [ProcedureType]
                open-input-file:       [ProcedureType]
                open-output-file:      [ProcedureType]
                open-file:             [ProcedureType]
                read-file-string:      [ProcedureType]
                read-file-u8vector:    [ProcedureType]
                read-file-lines:       [ProcedureType]
                write-file-u8vector:   [ProcedureType]
                file-exists?:          [ProcedureType]
                file-info:             [ProcedureType]
                file-size:             [ProcedureType]
                file-type:             [ProcedureType]
                delete-file:           [ProcedureType]
                rename-file:           [ProcedureType]
                create-directory:      [ProcedureType]
                create-directory*:     [ProcedureType]
                directory-files:       [ProcedureType]
                copy-file:             [ProcedureType]
                set-mtime-s!:          [ProcedureType]
                try-acquire-lock!:     [ProcedureType]
                release-lock!:         [ProcedureType]
                path-expand:           [ProcedureType]
                path-normalize:        [ProcedureType])
        CapabilitySliceContract))

(.def (HostStorageCap. self [CapabilitySliceBase.])
  feature-name: 'host-storage-capability
  slice-name:   'host.storage
  .contract:    HostStorageContract)

(def (%posix-call-with-input-file spec proc) (call-with-input-file spec proc))
(def (%posix-call-with-output-file spec proc) (call-with-output-file spec proc))
(def (%posix-open-input-file spec) (open-input-file spec))
(def (%posix-open-output-file spec) (open-output-file spec))
(def (%posix-open-file spec) (open-file spec))
(def (%posix-read-file-string p) (read-file-string p))
(def (%posix-read-file-u8vector p) (read-file-u8vector p))
(def (%posix-read-file-lines p) (read-file-lines p))
(def (%posix-write-file-u8vector p u8v) (write-file-u8vector p u8v))
(def (%posix-file-exists? p rest) (apply file-exists? p rest))
(def (%posix-file-info p rest) (apply file-info p rest))
(def (%posix-file-size p) (file-size p))
(def (%posix-file-type p) (file-type p))
(def (%posix-delete-file p) (delete-file p))
(def (%posix-rename-file oldp newp) (rename-file oldp newp))
(def (%posix-create-directory spec) (create-directory spec))
(def (%posix-create-directory* p) (create-directory* p))
(def (%posix-directory-files spec) (directory-files spec))
(def (%posix-copy-file src dst) (copy-file src dst))
(def (%posix-set-mtime-s! p mtime-s)
  (let ((t (seconds->time mtime-s)))
    (file-last-access-and-modification-times-set! p t t)
    (void)))
(def (%posix-path-expand p base) (if base (path-expand p base) (path-expand p)))
(def (%posix-path-normalize p) (path-normalize p))

(def (%posix-try-acquire-lock! lpath)
  (if (or (not (string? lpath)) (fx= (string-length (:- lpath :string)) 0))
    (values 'io-error #f)
    (with-catch
      (lambda (e)
        (if (Timeout? e)
          (values 'contended #f)
          (values 'io-error #f)))
      (lambda ()
        (let ((dev (open-output-file/lock lpath 0)))
          (values 'ok dev))))))

(def (%posix-release-lock! handle)
  (when (and handle (not (and (fixnum? handle) (fx< handle 0))))
    (with-catch %host-io-clock-port-record-fault! (lambda () (flock handle LOCK_UN)))
    (with-catch %host-io-clock-port-record-fault! (lambda () (device-close handle))))
  (void))

(.def (PosixHostStorageCap. self [HostStorageCap.])
  provider-id:           'posix-host-storage
  registered?:           #t
  call-with-input-file:  %posix-call-with-input-file
  call-with-output-file: %posix-call-with-output-file
  open-input-file:       %posix-open-input-file
  open-output-file:      %posix-open-output-file
  open-file:             %posix-open-file
  read-file-string:      %posix-read-file-string
  read-file-u8vector:    %posix-read-file-u8vector
  read-file-lines:       %posix-read-file-lines
  write-file-u8vector:   %posix-write-file-u8vector
  file-exists?:          %posix-file-exists?
  file-info:             %posix-file-info
  file-size:             %posix-file-size
  file-type:             %posix-file-type
  delete-file:           %posix-delete-file
  rename-file:           %posix-rename-file
  create-directory:      %posix-create-directory
  create-directory*:     %posix-create-directory*
  directory-files:       %posix-directory-files
  copy-file:             %posix-copy-file
  set-mtime-s!:          %posix-set-mtime-s!
  try-acquire-lock!:     %posix-try-acquire-lock!
  release-lock!:         %posix-release-lock!
  path-expand:           %posix-path-expand
  path-normalize:        %posix-path-normalize)

(def (%settings->path spec) => :string
  (cond
    ((string? spec) (:- spec :string))
    ((pair? spec)
     (let lp ((xs spec))
       => :string
       (cond
         ((or (null? xs) (null? (cdr xs))) "")
         ((eq? (car xs) path:) (:- (cadr xs) :string))
         (else (lp (cddr xs))))))
    (else "")))

(def (%settings-binary? spec) => :boolean
  (and (pair? spec)
       (let lp ((xs spec))
         => :boolean
         (cond
           ((or (null? xs) (null? (cdr xs))) #f)
           ((and (eq? (car xs) char-encoding:)
                 (or (eq? (cadr xs) 'ISO-8859-1) (eq? (cadr xs) 'latin1)))
            #t)
           (else (lp (cddr xs)))))))

(def (%string-split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (st 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
        ((fx>= i n)
         (let ((tail (if (fx< st n) (cons (substring s st n) acc) acc)))
           (:- (reverse tail) :list)))
        ((char=? (string-ref s i) #\newline)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%vfs-payload->string val) => :string
  (cond
    ((string? val) (:- val :string))
    ((u8vector? val) (:- (utf8->string val) :string))
    (else "")))

(def (%vfs-payload->u8vector val)
  (cond
    ((u8vector? val) val)
    ((string? val) (string->utf8 val))
    (else (u8vector))))

(def (%vfs-payload-size val) => :fixnum
  (cond
    ((u8vector? val) (u8vector-length val))
    ((string? val) (u8vector-length (string->utf8 val)))
    (else 0)))

(def (%string-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pn (string-length pfx))
        (sn (string-length s)))
    (and (fx<= pn sn)
         (string=? pfx (substring s 0 pn)))))

(def (%string-has-char? (s : :string) (ch : :char)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref s i) ch) #t)
        (else (lp (fx+ i 1)))))))

(def (make-host-storage-capability (id : :symbol) overrides)
  (.mix (.mix (.o provider-id: id registered?: #t) overrides)
        PosixHostStorageCap.))

(def (%alist-set xs (k : :string) v) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse (cons (cons k v) acc)) :list))
      ((string=? (caar cur) k)
       (:- (append (reverse acc) (cons (cons k v) (cdr cur))) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%alist-del xs (k : :string)) => :list
  (let lp ((cur xs) (acc '() :- :list))
    => :list
    (cond
      ((null? cur) (:- (reverse acc) :list))
      ((string=? (caar cur) k) (:- (append (reverse acc) (cdr cur)) :list))
      (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%alist-get xs (k : :string))
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (caar cur) k) (car cur))
      (else (lp (cdr cur))))))

(def (%cas-update-box! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (%lexical-join-path (base : :string) (rel : :string)) => :string
  (let ((bn (string-length base)))
    (cond
      ((fx= bn 0) rel)
      ((char=? (string-ref base (fx- bn 1)) #\/) (string-append base rel))
      (else (string-append base "/" rel)))))

(def (%lexical-path-expand (p : :string) base (vcwd : :string) (vhome : :string)) => :string
  (let ((pn (string-length p)))
    (cond
      ((and (fx> pn 0) (char=? (string-ref p 0) #\/)) p)
      ((string=? p "~") vhome)
      ((and (fx>= pn 2) (char=? (string-ref p 0) #\~) (char=? (string-ref p 1) #\/))
       (%lexical-join-path vhome (substring p 2 pn)))
      ((and (string? base) (fx> (string-length (:- base :string)) 0))
       (%lexical-join-path (%lexical-path-expand (:- base :string) #f vcwd vhome) p))
      (else (%lexical-join-path vcwd p)))))

(def (%lexical-path-normalize (p : :string) (vcwd : :string) (vhome : :string)) => :string
  (let* ((abs (%lexical-path-expand p #f vcwd vhome))
         (n   (string-length abs)))
    (let lp ((i 0 :- :fixnum) (st 0 :- :fixnum) (stack '()))
      (if (fx> i n)
        (let ((segs (reverse stack)))
          (if (null? segs)
            "/"
            (let join ((xs segs) (acc ""))
              (if (null? xs) acc (join (cdr xs) (string-append acc "/" (:- (car xs) :string)))))))
        (let ((sep? (or (fx= i n) (char=? (string-ref abs i) #\/))))
          (if sep?
            (let ((seg (if (fx> i st) (substring abs st i) "")))
              (lp (fx+ i 1) (fx+ i 1)
                  (cond
                    ((or (fx= (string-length seg) 0) (string=? seg ".")) stack)
                    ((string=? seg "..") (if (pair? stack) (cdr stack) '()))
                    (else (cons seg stack)))))
            (lp (fx+ i 1) st stack)))))))

;; Wait-free CAS-COW in-memory VFS (ZERO physical disk access, atomic rename!).
(def (make-hermetic-host-storage-capability (initial-alist : :list := '())
                                            cwd:  (virtual-cwd  : :string := "/")
                                            home: (virtual-home : :string := "/vfs/home"))
  (let ((tbl-box    (make-atomic-box (:- initial-alist :list)))
        (dirs-box   (make-atomic-box '()))
        (mtimes-box (make-atomic-box '()))
        (locks-box  (make-atomic-box '())))
    (let* ((%lookup (lambda (p)
                      (let ((pair (%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p)))
                        (and pair (cdr pair)))))
           (%mtime  (lambda (p)
                      (let ((pair (%alist-get (:- (atomic-box-ref mtimes-box (memory-order acquire)) :list) p)))
                        (if pair (cdr pair) (host-clock-now-s)))))
           (%open-in (lambda (spec)
                       (let* ((p (:- (%settings->path spec) :string))
                              (v (%lookup p)))
                         (unless v (error "hermetic-host-storage: file not found" p))
                         (if (or (u8vector? v) (%settings-binary? spec))
                           (open-input-u8vector (%vfs-payload->u8vector v))
                           (open-input-string (%vfs-payload->string v)))))))
      (.mix (.o provider-id: 'hermetic-host-storage
                registered?: #t
                vfs-box:     tbl-box
                vfs-dirs:    dirs-box
                call-with-input-file:
                  (lambda (spec proc)
                    (let ((p (%open-in spec)))
                      (try (proc p) (finally (close-port p)))))
                call-with-output-file:
                  (lambda (spec proc)
                    (let* ((path (%settings->path spec))
                           (bin? (%settings-binary? spec))
                           (port (if bin? (open-output-u8vector) (open-output-string))))
                      (let ((res (try (proc port) (finally (close-output-port port)))))
                        (let ((payload (if bin? (get-output-u8vector port) (get-output-string port))))
                          (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs path payload))))
                        res)))
                open-input-file: %open-in
                open-output-file:
                  (lambda (spec)
                    (if (%settings-binary? spec) (open-output-u8vector) (open-output-string)))
                open-file: %open-in
                read-file-string:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload->string v)))
                read-file-u8vector:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload->u8vector v)))
                read-file-lines:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%string-split-lines (%vfs-payload->string v))))
                write-file-u8vector:
                  (lambda (p u8v)
                    (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs p u8v)))
                    (void))
                file-exists?:
                  (lambda (p _rest)
                    (or (and (%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p) #t)
                        (and (%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p) #t)))
                file-info:
                  (lambda (p _rest)
                    (let ((v (%lookup p)))
                      (cond
                        (v (vector 'hermetic-file-info 'regular (%vfs-payload-size v) (%mtime p)))
                        ((%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p)
                         (vector 'hermetic-file-info 'directory 0 (%mtime p)))
                        (else (error "hermetic-host-storage: file not found" p)))))
                file-size:
                  (lambda (p)
                    (let ((v (%lookup p)))
                      (unless v (error "hermetic-host-storage: file not found" p))
                      (%vfs-payload-size v)))
                file-type:
                  (lambda (p)
                    (cond
                      ((%alist-get (:- (atomic-box-ref dirs-box (memory-order acquire)) :list) p) 'directory)
                      ((%alist-get (:- (atomic-box-ref tbl-box (memory-order acquire)) :list) p) 'regular)
                      (else (error "hermetic-host-storage: file not found" p))))
                delete-file:
                  (lambda (p)
                    (%cas-update-box! tbl-box (lambda (xs) (%alist-del xs p)))
                    (void))
                rename-file:
                  (lambda (oldp newp)
                    (let ((found? #f))
                      (%cas-update-box!
                        tbl-box
                        (lambda (xs)
                          (let ((pair (%alist-get xs oldp)))
                            (if (not pair)
                              (begin (set! found? #f) xs)
                              (begin
                                (set! found? #t)
                                (if (string=? oldp newp)
                                  xs
                                  (%alist-set (%alist-del xs oldp) newp (cdr pair))))))))
                      (unless found?
                        (error "hermetic-host-storage: rename source missing" oldp))
                      (void)))
                create-directory:
                  (lambda (spec)
                    (let ((d (%settings->path spec)))
                      (%cas-update-box! dirs-box (lambda (xs) (%alist-set xs d #t))))
                    (void))
                create-directory*:
                  (lambda (p)
                    (%cas-update-box! dirs-box (lambda (xs) (%alist-set xs p #t)))
                    (void))
                directory-files:
                  (lambda (spec)
                    (let* ((dir (%settings->path spec))
                           (pfx (if (and (fx> (string-length dir) 0)
                                         (char=? (string-ref dir (fx- (string-length dir) 1)) #\/))
                                  dir
                                  (string-append dir "/")))
                           (plen (string-length pfx))
                           (xs (:- (atomic-box-ref tbl-box (memory-order acquire)) :list)))
                      (let lp ((cur xs) (out '() :- :list))
                        => :list
                        (if (null? cur)
                          out
                          (let ((k (caar cur)))
                            (if (and (string? k) (%string-prefix? pfx k))
                              (let ((rel (substring k plen (string-length k))))
                                (if (and (fx> (string-length rel) 0)
                                         (not (%string-has-char? rel #\/)))
                                  (lp (cdr cur) (cons rel out))
                                  (lp (cdr cur) out)))
                              (lp (cdr cur) out)))))))
                copy-file:
                  (lambda (src dst)
                    (let ((v (%lookup src)))
                      (unless v (error "hermetic-host-storage: copy source missing" src))
                      (%cas-update-box! tbl-box (lambda (xs) (%alist-set xs dst v)))
                      (void)))
                set-mtime-s!:
                  (lambda (p mtime-s)
                    (let ((fl (if (flonum? mtime-s) mtime-s (exact->inexact mtime-s))))
                      (%cas-update-box! mtimes-box (lambda (xs) (%alist-set xs p fl))))
                    (void))
                try-acquire-lock!:
                  (lambda (lpath)
                    (if (or (not (string? lpath)) (fx= (string-length (:- lpath :string)) 0))
                      (values 'io-error #f)
                      (let lp ()
                        (let ((old (:- (atomic-box-ref locks-box (memory-order acquire)) :list)))
                          (if (%alist-get old lpath)
                            (values 'contended #f)
                            (let ((nxt (cons (cons lpath #t) old)))
                              (if (eq? (atomic-box-compare-and-swap!
                                         locks-box old nxt (memory-order acquire-release))
                                       old)
                                (values 'ok (cons 'hermetic-flock lpath))
                                (lp))))))))
                release-lock!:
                  (lambda (handle)
                    (when (and (pair? handle) (eq? (car handle) 'hermetic-flock) (string? (cdr handle)))
                      (let ((p (cdr handle)))
                        (%cas-update-box! locks-box (lambda (xs) (%alist-del xs p)))))
                    (void))
                path-expand:
                  (lambda (p base) (%lexical-path-expand (:- p :string) base virtual-cwd virtual-home))
                path-normalize:
                  (lambda (p) (%lexical-path-normalize (:- p :string) virtual-cwd virtual-home)))
            HostStorageCap.))))

(def (host-storage-capability? x) => :boolean
  (capability-slice-instance? x HostStorageCap.))

(def (register-host-storage-capability! cap)  (register-capability-slice! 'host.storage cap))
(def (unregister-host-storage-capability!)    (unregister-capability-slice! 'host.storage))
(def (active-host-storage-capability)         (or (active-capability-slice 'host.storage) PosixHostStorageCap.))
(def (with-host-storage-capability cap thunk) (with-capability-slice 'host.storage cap thunk))

(def (host-storage-call-with-input-file spec proc)
  ((.@ (active-host-storage-capability) call-with-input-file) spec proc))
(def (host-storage-call-with-output-file spec proc)
  ((.@ (active-host-storage-capability) call-with-output-file) spec proc))
(def (host-storage-open-input-file spec)
  ((.@ (active-host-storage-capability) open-input-file) spec))
(def (host-storage-open-output-file spec)
  ((.@ (active-host-storage-capability) open-output-file) spec))
(def (host-storage-open-file spec)
  ((.@ (active-host-storage-capability) open-file) spec))
(def (host-storage-read-file-string p)
  ((.@ (active-host-storage-capability) read-file-string) p))
(def (host-storage-read-file-u8vector p)
  ((.@ (active-host-storage-capability) read-file-u8vector) p))
(def (host-storage-read-file-lines p)
  ((.@ (active-host-storage-capability) read-file-lines) p))
(def (host-storage-write-file-u8vector p u8v)
  ((.@ (active-host-storage-capability) write-file-u8vector) p u8v))
(def (host-storage-file-exists? p . rest)
  ((.@ (active-host-storage-capability) file-exists?) p rest))
(def (host-storage-file-info p . rest)
  ((.@ (active-host-storage-capability) file-info) p rest))
(def (host-file-info-type fi)
  (if (and (vector? fi) (fx>= (vector-length fi) 3) (eq? (vector-ref fi 0) 'hermetic-file-info))
    (vector-ref fi 1)
    (file-info-type fi)))
(def (host-file-info-size fi) => :integer
  (if (and (vector? fi) (fx>= (vector-length fi) 3) (eq? (vector-ref fi 0) 'hermetic-file-info))
    (:- (vector-ref fi 2) :integer)
    (:- (file-info-size fi) :integer)))
(def (host-file-info-mtime-s fi) => :flonum
  (if (and (vector? fi) (fx>= (vector-length fi) 4) (eq? (vector-ref fi 0) 'hermetic-file-info))
    (let ((m (vector-ref fi 3)))
      (if (flonum? m) (:- m :flonum) (:- (exact->inexact m) :flonum)))
    (:- (exact->inexact (time->seconds (file-info-last-modification-time fi))) :flonum)))
(def (host-storage-file-size p)
  ((.@ (active-host-storage-capability) file-size) p))
(def (host-storage-file-type p)
  ((.@ (active-host-storage-capability) file-type) p))
(def (host-storage-delete-file p)
  ((.@ (active-host-storage-capability) delete-file) p))
(def (host-storage-rename-file oldp newp)
  ((.@ (active-host-storage-capability) rename-file) oldp newp))
(def (host-storage-create-directory spec)
  ((.@ (active-host-storage-capability) create-directory) spec))
(def (host-storage-create-directory* p)
  ((.@ (active-host-storage-capability) create-directory*) p))
(def (host-storage-directory-files spec)
  ((.@ (active-host-storage-capability) directory-files) spec))
(def (host-storage-copy-file src dst)
  ((.@ (active-host-storage-capability) copy-file) src dst))
(def (host-storage-set-mtime-s! (p : :string) mtime-s)
  ((.@ (active-host-storage-capability) set-mtime-s!) p mtime-s))
(def (host-storage-try-acquire-lock! lpath)
  ((.@ (active-host-storage-capability) try-acquire-lock!) lpath))
(def (host-storage-release-lock! handle)
  ((.@ (active-host-storage-capability) release-lock!) handle))
(def (host-storage-path-expand (p : :string) (base #f)) => :string
  (:- ((.@ (active-host-storage-capability) path-expand) p base) :string))
(def (host-storage-path-normalize (p : :string)) => :string
  (:- ((.@ (active-host-storage-capability) path-normalize) p) :string))

;; ── 3. HostTransportCap. (`host.transport`) ────────────────────────────────

(define-type HostTransportContract
  (.mix (Record open-tcp-client: [ProcedureType]
                open-tcp-server: [ProcedureType]
                tcp-connect:     [ProcedureType]
                tcp-listen:      [ProcedureType]
                http-get:        [ProcedureType]
                http-post:       [ProcedureType])
        CapabilitySliceContract))

(.def (HostTransportCap. self [CapabilitySliceBase.])
  feature-name: 'host-transport-capability
  slice-name:   'host.transport
  .contract:    HostTransportContract)

(def (%posix-open-tcp-client spec) (open-tcp-client spec))
(def (%posix-open-tcp-server spec) (open-tcp-server spec))
(def (%posix-tcp-connect addr rest) (apply tcp-connect addr rest))
(def (%posix-tcp-listen addr rest) (apply tcp-listen addr rest))
(def (%posix-http-get url headers) (http-get url headers: headers))
(def (%posix-http-post url headers body) (http-post url headers: headers body: body))

(.def (PosixHostTransportCap. self [HostTransportCap.])
  provider-id:     'posix-host-transport
  registered?:     #t
  open-tcp-client: %posix-open-tcp-client
  open-tcp-server: %posix-open-tcp-server
  tcp-connect:     %posix-tcp-connect
  tcp-listen:      %posix-tcp-listen
  http-get:        %posix-http-get
  http-post:       %posix-http-post)

(def (make-host-transport-capability (id : :symbol) overrides)
  (.mix (.mix (.o provider-id: id registered?: #t) overrides)
        PosixHostTransportCap.))

(def (make-hermetic-host-transport-capability
       open-tcp-client: (%open-client (lambda (spec) (error "hermetic-host-transport: physical tcp-client blocked" spec)))
       open-tcp-server: (%open-server (lambda (spec) (error "hermetic-host-transport: physical tcp-server blocked" spec)))
       tcp-connect:     (%tcp-conn    (lambda (addr _rest) (error "hermetic-host-transport: physical tcp-connect blocked" addr)))
       tcp-listen:      (%tcp-list    (lambda (addr _rest) (error "hermetic-host-transport: physical tcp-listen blocked" addr)))
       http-get:        (%http-get    (lambda (url _headers) (error "hermetic-host-transport: physical http-get blocked" url)))
       http-post:       (%http-post   (lambda (url _headers _body) (error "hermetic-host-transport: physical http-post blocked" url))))
  (.mix (.o provider-id:     'hermetic-host-transport
            registered?:     #t
            open-tcp-client: %open-client
            open-tcp-server: %open-server
            tcp-connect:     %tcp-conn
            tcp-listen:      %tcp-list
            http-get:        %http-get
            http-post:       %http-post)
        HostTransportCap.))

(def (host-transport-capability? x) => :boolean
  (capability-slice-instance? x HostTransportCap.))

(def (register-host-transport-capability! cap)  (register-capability-slice! 'host.transport cap))
(def (unregister-host-transport-capability!)    (unregister-capability-slice! 'host.transport))
(def (active-host-transport-capability)         (or (active-capability-slice 'host.transport) PosixHostTransportCap.))
(def (with-host-transport-capability cap thunk) (with-capability-slice 'host.transport cap thunk))

(def (host-transport-open-tcp-client spec)
  ((.@ (active-host-transport-capability) open-tcp-client) spec))
(def (host-transport-open-tcp-server spec)
  ((.@ (active-host-transport-capability) open-tcp-server) spec))
(def (host-transport-tcp-connect addr . rest)
  ((.@ (active-host-transport-capability) tcp-connect) addr rest))
(def (host-transport-tcp-listen addr . rest)
  ((.@ (active-host-transport-capability) tcp-listen) addr rest))
(def (host-transport-http-get url headers: (headers #f))
  ((.@ (active-host-transport-capability) http-get) url headers))
(def (host-transport-http-post url headers: (headers #f) body: (body #f))
  ((.@ (active-host-transport-capability) http-post) url headers body))

;; Pure-Scheme Hermetic HTTP Client Response + Polymorphic Accessors
(defstruct %hermetic-http-client-response (status headers content) final: #t)

(def hermetic-http-client-response? %hermetic-http-client-response?)

(def (make-hermetic-http-client-response (status : :fixnum)
                                         (content '#u8())
                                         (headers : :list := '()))
  (let ((u8 (cond
              ((u8vector? content) content)
              ((string? content)   (string->utf8 content))
              (else                '#u8()))))
    (make-%hermetic-http-client-response status headers u8)))

(def (host-http-client-response-status resp) => :fixnum
  (if (%hermetic-http-client-response? resp)
    (:- (%hermetic-http-client-response-status resp) :fixnum)
    (:- (Request-status resp) :fixnum)))

(def (host-http-client-response-content resp) => :u8vector
  (if (%hermetic-http-client-response? resp)
    (:- (%hermetic-http-client-response-content resp) :u8vector)
    (:- (Request-content resp) :u8vector)))

(def (host-http-client-response-headers resp) => :list
  (if (%hermetic-http-client-response? resp)
    (:- (%hermetic-http-client-response-headers resp) :list)
    (:- (Request-headers resp) :list)))

(def (host-http-client-response-text resp) => :string
  (utf8->string (host-http-client-response-content resp)))

(for-each materialize-capability-slice! (list HostClockCap. GambitHostClockCap. HostStorageCap. PosixHostStorageCap. HostTransportCap. PosixHostTransportCap.))
