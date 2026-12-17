;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host Endpoints, Paths, Toolchain & Binary Port Lifecycle
;;; Capability (`std/contracts/host-endpoints-and-paths-capability.ss`).
;;;
;;; Implements Physical Slice #17 (`host.endpoints-paths`, world slice #27 of 27)
;;; in Kontinuum's orthogonal physical-world port architecture:
;;;   - Encapsulates loopback address defaults & predicates (`127.0.0.1` / `localhost`)
;;;   - Encapsulates physical cache, build-runtime, and model-store root paths
;;;     (`.cache/...`, `.gerbil/...`, `.cache/models/...`)
;;;   - Encapsulates host toolchain & OS-probe executable resolution (`clang`, `sh`, `ps`)
;;;   - Encapsulates polymorphic Gambit binary-port lifecycle & subu8vector I/O
;;;     (`close-port`, `close-input-port`, `close-output-port`,
;;;      `read-subu8vector`, `write-subu8vector`) with pure-Scheme hermetic byte ports.
;;;
;;; Proven in `dev/proofs/lean/TotalStdIoPortAndHostTopologyClosureSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss"
        "host-os-port-capability.ss")

(export
  ;; Slice #17: HostEndpointsAndPathsCap. (`host.endpoints-paths`)
  HostEndpointsAndPathsContract
  HostEndpointsAndPathsCap.
  DefaultHostEndpointsAndPathsCap.
  make-host-endpoints-and-paths-capability
  make-hermetic-host-endpoints-and-paths-capability
  host-endpoints-and-paths-capability?
  register-host-endpoints-and-paths-capability!
  unregister-host-endpoints-and-paths-capability!
  active-host-endpoints-and-paths-capability
  with-host-endpoints-and-paths-capability
  hermetic-host-endpoints-and-paths-query-count
  ;; 11 Polymorphic Host Topology & Toolchain Operations
  host-default-loopback-address
  host-loopback-address?
  host-cache-root
  host-cache-subpath
  host-build-runtime-root
  host-build-runtime-subpath
  host-models-root
  host-model-dir-for-id
  host-config-dir
  host-default-c-compiler
  host-default-shell-executable
  host-default-ps-executable
  host-rel-subpath-safe?
  ;; Pure-Scheme Hermetic Byte Port & 5 Polymorphic Binary Port Lifecycle Ops
  make-hermetic-byte-port
  hermetic-byte-port?
  hermetic-byte-port-bytes
  hermetic-byte-port-closed?
  hermetic-byte-port-position
  host-port-close!
  host-port-close-input!
  host-port-close-output!
  host-port-read-subu8vector!
  host-port-input-byte-position!
  host-port-write-subu8vector!)

(declare (block) (standard-bindings) (extended-bindings))

(def (host-rel-subpath-safe? rel) => :boolean
  (if (not (string? rel))
    #f
    (let ((n (string-length rel)))
      (if (let lp ((i 0) (seg-start 0))
            (if (fx>= i n)
              (not (and (fx= (fx- n seg-start) 2)
                        (char=? (string-ref rel seg-start) #\.)
                        (char=? (string-ref rel (fx+ seg-start 1)) #\.)))
              (let ((ch (string-ref rel i)))
                (cond
                  ((or (char=? ch #\nul) (char=? ch #\\)) #f)
                  ((char=? ch #\/)
                   (if (and (fx= (fx- i seg-start) 2)
                            (char=? (string-ref rel seg-start) #\.)
                            (char=? (string-ref rel (fx+ seg-start 1)) #\.))
                     #f
                     (lp (fx+ i 1) (fx+ i 1))))
                  (else (lp (fx+ i 1) seg-start))))))
        #t
        #f))))

(def (%join-rel-path (root : :string) (rel : :string)) => :string
  (unless (and (string? root) (fx> (string-length root) 0))
    (error "host-endpoints-and-paths: root path must be a non-empty string" root))
  (unless (host-rel-subpath-safe? rel)
    (error "host-endpoints-and-paths: unsafe relative subpath (traversal/NUL/backslash rejected)" rel))
  (let ((rlen (string-length root))
        (plen (string-length rel)))
    (cond
      ((fx= plen 0) root)
      ((and (fx> rlen 0) (char=? (string-ref root (fx- rlen 1)) #\/))
       (if (char=? (string-ref rel 0) #\/)
         (string-append root (substring rel 1 plen))
         (string-append root rel)))
      ((char=? (string-ref rel 0) #\/)
       (string-append root rel))
      (else
       (string-append root "/" rel)))))

(def (%host-default-loopback) => :string
  "127.0.0.1")

(def (%host-loopback-address? addr) => :boolean
  (and (string? addr)
       (or (string=? addr "127.0.0.1")
           (string=? addr "localhost")
           (string=? addr "::1"))))

(def (%host-cache-root) => :string
  ".cache")

(def (%host-build-runtime-root) => :string
  ".gerbil")

(def (%host-models-root) => :string
  (let ((env (host-env-get "KONTINUUM_MODELS_ROOT" #f)))
    (if (and (string? env) (fx> (string-length env) 0))
      (:- env :string)
      (%join-rel-path (%host-cache-root) "models"))))

(def (%host-default-c-compiler) => :string
  (let ((p (host-process-resolve-executable "clang")))
    (if (string? p) (:- p :string) "clang")))

(def (%host-default-shell-executable) => :string
  (let ((p (host-process-resolve-executable "sh")))
    (if (string? p) (:- p :string) "sh")))

(def (%host-default-ps-executable) => :string
  (let ((p (host-process-resolve-executable "ps")))
    (if (string? p) (:- p :string) "ps")))

(define-type HostEndpointsAndPathsContract
  (.mix (Record default-loopback-address:  [ProcedureType]
                loopback-address?:         [ProcedureType]
                cache-root:                [ProcedureType]
                build-runtime-root:        [ProcedureType]
                models-root:               [ProcedureType]
                default-c-compiler:        [ProcedureType]
                default-shell-executable:  [ProcedureType]
                default-ps-executable:     [ProcedureType])
        CapabilitySliceContract))

(.def (HostEndpointsAndPathsCap. self [CapabilitySliceBase.])
  feature-name: 'host-endpoints-and-paths-capability
  slice-name:   'host.endpoints-paths
  .contract:    HostEndpointsAndPathsContract)

(.def (DefaultHostEndpointsAndPathsCap. self [HostEndpointsAndPathsCap.])
  provider-id:              'native-host-endpoints-and-paths
  registered?:              #t
  default-loopback-address: %host-default-loopback
  loopback-address?:        %host-loopback-address?
  cache-root:               %host-cache-root
  build-runtime-root:       %host-build-runtime-root
  models-root:              %host-models-root
  default-c-compiler:       %host-default-c-compiler
  default-shell-executable: %host-default-shell-executable
  default-ps-executable:    %host-default-ps-executable)

(def (make-host-endpoints-and-paths-capability
       (id : :symbol)
       default-loopback-address: (%loopback #f)
       loopback-address?:        (%loopback? #f)
       cache-root:               (%cache-root #f)
       build-runtime-root:       (%build-root #f)
       models-root:              (%models-root #f)
       default-c-compiler:       (%cc #f)
       default-shell-executable: (%sh #f)
       default-ps-executable:    (%ps #f))
  (.mix (.o provider-id:              id
            registered?:              #t
            default-loopback-address: (or %loopback %host-default-loopback)
            loopback-address?:        (or %loopback? %host-loopback-address?)
            cache-root:               (or %cache-root %host-cache-root)
            build-runtime-root:       (or %build-root %host-build-runtime-root)
            models-root:              (or %models-root %host-models-root)
            default-c-compiler:       (or %cc %host-default-c-compiler)
            default-shell-executable: (or %sh %host-default-shell-executable)
            default-ps-executable:    (or %ps %host-default-ps-executable))
        HostEndpointsAndPathsCap.))

(def (make-hermetic-host-endpoints-and-paths-capability
       (id : :symbol := 'hermetic-host-endpoints-and-paths)
       loopback:           (%loopback-str   : :string := "127.0.0.1")
       cache-root:         (%cache-str      : :string := "/hermetic/cache")
       build-runtime-root: (%build-str      : :string := "/hermetic/runtime")
       models-root:        (%models-str     : :string := "/hermetic/models")
       c-compiler:         (%cc-str         : :string := "hermetic-cc")
       shell-executable:   (%sh-str         : :string := "hermetic-sh")
       ps-executable:      (%ps-str         : :string := "hermetic-ps"))
  (for-each (lambda (s)
              (unless (and (string? s) (fx> (string-length s) 0))
                (error "make-hermetic-host-endpoints-and-paths-capability: topology/toolchain string must be non-empty" s)))
            (list %loopback-str %cache-str %build-str %models-str %cc-str %sh-str %ps-str))
  (let ((%queries-box (make-atomic-fxbox 0)))
    (.mix (.o provider-id:  id
              registered?:  #t
              queries-box:  %queries-box
              default-loopback-address:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %loopback-str)
              loopback-address?:
                (lambda (addr)
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  (and (string? addr)
                       (or (string=? addr %loopback-str)
                           (string=? addr "127.0.0.1")
                           (string=? addr "localhost")
                           (string=? addr "::1"))))
              cache-root:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %cache-str)
              build-runtime-root:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %build-str)
              models-root:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %models-str)
              default-c-compiler:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %cc-str)
              default-shell-executable:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %sh-str)
              default-ps-executable:
                (lambda ()
                  (atomic-fxbox-fetch-add! %queries-box 1 (memory-order relaxed))
                  %ps-str))
          HostEndpointsAndPathsCap.)))

(def (host-endpoints-and-paths-capability? x) => :boolean
  (capability-slice-instance? x HostEndpointsAndPathsCap.))

(def (register-host-endpoints-and-paths-capability! cap)
  (register-capability-slice! 'host.endpoints-paths cap))

(def (unregister-host-endpoints-and-paths-capability!)
  (unregister-capability-slice! 'host.endpoints-paths))

(def (active-host-endpoints-and-paths-capability)
  (or (active-capability-slice 'host.endpoints-paths)
      DefaultHostEndpointsAndPathsCap.))

(def (with-host-endpoints-and-paths-capability cap thunk)
  (with-capability-slice 'host.endpoints-paths cap thunk))

(def (hermetic-host-endpoints-and-paths-query-count cap) => :fixnum
  (let ((b (.@ cap queries-box)))
    (if b
      (atomic-fxbox-ref b (memory-order acquire))
      0)))

;; ── 11 Polymorphic Host Topology & Toolchain Operations ────────────────────

(def (host-default-loopback-address) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) default-loopback-address)) :string))

(def (host-loopback-address? addr) => :boolean
  (and ((.@ (active-host-endpoints-and-paths-capability) loopback-address?) addr) #t))

(def (host-cache-root) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) cache-root)) :string))

(def (host-cache-subpath (rel : :string)) => :string
  (%join-rel-path (host-cache-root) rel))

(def (host-build-runtime-root) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) build-runtime-root)) :string))

(def (host-build-runtime-subpath (rel : :string)) => :string
  (%join-rel-path (host-build-runtime-root) rel))

(def (host-models-root) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) models-root)) :string))

(def (host-model-dir-for-id (model-id : :string)) => :string
  (%join-rel-path (host-models-root) model-id))

(def (host-config-dir) => :string
  (let ((env (host-env-get "KONTINUUM_CONFIG_DIR" #f)))
    (if (and (string? env) (fx> (string-length env) 0))
      (:- env :string)
      ".data/config")))

(def (host-default-c-compiler) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) default-c-compiler)) :string))

(def (host-default-shell-executable) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) default-shell-executable)) :string))

(def (host-default-ps-executable) => :string
  (:- ((.@ (active-host-endpoints-and-paths-capability) default-ps-executable)) :string))

;; ── Pure-Scheme Hermetic Byte Port & 5 Polymorphic Binary Port Lifecycle Ops ─

(defstruct %hermetic-byte-port
  (buf-box pos-box closed?-box)
  final: #t)

(def hermetic-byte-port? %hermetic-byte-port?)

(def (make-hermetic-byte-port (initial-bytes : :u8vector := (make-u8vector 0)))
  (let* ((n   (u8vector-length initial-bytes))
         (cp  (make-u8vector n 0)))
    (when (fx> n 0)
      (subu8vector-move! initial-bytes 0 n cp 0))
    (make-%hermetic-byte-port (make-atomic-box cp)
                              (make-atomic-fxbox 0)
                              (make-atomic-box #f))))

(def (hermetic-byte-port-bytes port) => :u8vector
  (let* ((src (:- (atomic-box-ref (%hermetic-byte-port-buf-box port) (memory-order acquire)) :u8vector))
         (n   (u8vector-length src))
         (out (make-u8vector n 0)))
    (when (fx> n 0)
      (subu8vector-move! src 0 n out 0))
    out))

(def (hermetic-byte-port-closed? port) => :boolean
  (and (atomic-box-ref (%hermetic-byte-port-closed?-box port) (memory-order acquire)) #t))

(def (hermetic-byte-port-position port) => :fixnum
  (atomic-fxbox-ref (%hermetic-byte-port-pos-box port) (memory-order acquire)))

(def (host-port-close! port) => :void
  (if (%hermetic-byte-port? port)
    (begin
      (atomic-box-set! (%hermetic-byte-port-closed?-box port) #t (memory-order release))
      (void))
    (begin
      (close-port port)
      (void))))

(def (host-port-close-input! port) => :void
  (if (%hermetic-byte-port? port)
    (begin
      (atomic-box-set! (%hermetic-byte-port-closed?-box port) #t (memory-order release))
      (void))
    (begin
      (close-input-port port)
      (void))))

(def (host-port-close-output! port) => :void
  (if (%hermetic-byte-port? port)
    (begin
      (atomic-box-set! (%hermetic-byte-port-closed?-box port) #t (memory-order release))
      (void))
    (begin
      (close-output-port port)
      (void))))

(def (host-port-read-subu8vector! (buf : :u8vector) (start : :fixnum) (end : :fixnum) port) => :fixnum
  (let ((blen (u8vector-length buf)))
    (unless (and (fx>= start 0) (fx<= start end) (fx<= end blen))
      (error "host-port-read-subu8vector!: invalid buffer slice bounds"
             (list 'start start 'end end 'buf-len blen))))
  (if (%hermetic-byte-port? port)
    (let* ((want (fx- end start)))
      (if (or (fx<= want 0) (hermetic-byte-port-closed? port))
        0
        (let* ((src   (:- (atomic-box-ref (%hermetic-byte-port-buf-box port) (memory-order acquire)) :u8vector))
               (len   (u8vector-length src))
               (pbox  (%hermetic-byte-port-pos-box port)))
          (let lp ()
            (if (hermetic-byte-port-closed? port)
              0
              (let* ((pos   (atomic-fxbox-ref pbox (memory-order acquire)))
                     (avail (fxmax 0 (fx- len pos)))
                     (take  (fxmin want avail)))
                (if (fx<= take 0)
                  0
                  (if (fx= (atomic-fxbox-compare-and-swap! pbox pos (fx+ pos take) (memory-order acquire-release)) pos)
                    (begin
                      (subu8vector-move! src pos (fx+ pos take) buf start)
                      take)
                    (lp)))))))))
    (:- (read-subu8vector buf start end port) :fixnum)))

(def (host-port-write-subu8vector! (buf : :u8vector) (start : :fixnum) (end : :fixnum) port) => :fixnum
  (let ((blen (u8vector-length buf)))
    (unless (and (fx>= start 0) (fx<= start end) (fx<= end blen))
      (error "host-port-write-subu8vector!: invalid buffer slice bounds"
             (list 'start start 'end end 'buf-len blen))))
  (if (%hermetic-byte-port? port)
    (let ((n (fx- end start)))
      (if (or (fx<= n 0) (hermetic-byte-port-closed? port))
        0
        (let lp ()
          (if (hermetic-byte-port-closed? port)
            0
            (let* ((old (:- (atomic-box-ref (%hermetic-byte-port-buf-box port) (memory-order acquire)) :u8vector))
                   (olen (u8vector-length old))
                   (nxt (make-u8vector (fx+ olen n) 0)))
              (when (fx> olen 0)
                (subu8vector-move! old 0 olen nxt 0))
              (subu8vector-move! buf start end nxt olen)
              (if (eq? (atomic-box-compare-and-swap! (%hermetic-byte-port-buf-box port)
                                                     old nxt (memory-order acquire-release))
                       old)
                n
                (lp)))))))
    (:- (write-subu8vector buf start end port) :fixnum)))

(def (host-port-input-byte-position! port (pos : :integer)) => :integer
  (if (%hermetic-byte-port? port)
    (begin
      (when (hermetic-byte-port-closed? port)
        (error "host-port-input-byte-position!: cannot seek closed hermetic byte port"))
      (let* ((src (:- (atomic-box-ref (%hermetic-byte-port-buf-box port) (memory-order acquire)) :u8vector))
             (lim (u8vector-length src))
             (clamped (cond ((<= pos 0) 0)
                            ((>= pos lim) lim)
                            (else (:- pos :fixnum)))))
        (atomic-fxbox-set! (%hermetic-byte-port-pos-box port) clamped (memory-order release))
        clamped))
    (:- (input-port-byte-position port pos) :integer)))

(for-each materialize-capability-slice! (list HostEndpointsAndPathsCap. DefaultHostEndpointsAndPathsCap.))
