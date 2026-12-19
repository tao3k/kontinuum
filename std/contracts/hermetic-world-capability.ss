;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Unified 17-Slice Physical / 27-Slice Total Hermetic
;;; World Capability (`std/contracts/hermetic-world-capability.ss`).
;;;
;;; Eliminates manual slice nesting by composing ALL 17 orthogonal
;;; physical-world capability slices (+ 10 substrate control/probe/ISA slices =
;;; 27 total slices) into ONE atomic POO world object with exact LIFO
;;; `dynamic-wind` unwind and live 27/27 hermetic audit:
;;;   01. `device.blind-gpu`     (`BlindGpuDeviceCap.`)
;;;   02. `host.clock`           (`HostClockCap.`)
;;;   03. `host.storage`         (`HostStorageCap.`)
;;;   04. `host.transport`       (`HostTransportCap.`)
;;;   05. `host.env`             (`HostEnvCap.`)
;;;   06. `host.process`         (`HostProcessCap.`)
;;;   07. `host.telemetry`       (`HostOsTelemetryCap.`)
;;;   08. `host.signal`          (`HostSignalCap.`)
;;;   09. `host.block-device`    (`HostBlockDeviceCap.`)
;;;   10. `host.wake-pipe`       (`HostWakePipeCap.`)
;;;   11. `host.http-server`     (`HostHttpServerCap.`)
;;;   12. `host.entropy`         (`HostEntropyCap.`)
;;;   13. `host.console`         (`HostConsoleCap.`)
;;;   14. `host.crypto`          (`HostCryptoCap.`)
;;;   15. `host.ensemble`        (`HostEnsembleCap.`)
;;;   16. `host.thread`          (`HostThreadCap.`)
;;;   17. `host.endpoints-paths` (`HostEndpointsAndPathsCap.`)
;;;
;;; Proven in `dev/proofs/lean/TotalHermeticWorldAndOsClosureSafety.lean`,
;;; `dev/proofs/lean/TotalThreadSocketAndAdapterBoundaryClosureSafety.lean`, and
;;; `dev/proofs/lean/TotalStdIoPortAndHostTopologyClosureSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss"
        "blind-gpu-device-capability.ss"
        "host-io-clock-port-capability.ss"
        "host-os-port-capability.ss"
        "host-device-port-capability.ss"
        "host-console-port-capability.ss"
        "host-http-port-capability.ss"
        "host-crypto-ensemble-port-capability.ss"
        "host-thread-port-capability.ss"
        "host-endpoints-and-paths-capability.ss"
        "substrate-residency-port-capability.ss"
        "substrate-platform-port-capability.ss"
        "host-os-probe-port-capability.ss"
        "substrate-isa-caps-port-capability.ss")

(export
  +physical-world-slice-names+
  +physical-world-slice-count+
  +total-hermetic-world-slice-names+
  +total-hermetic-world-slice-count+
  HermeticWorldContract
  HermeticWorldCap.
  make-hermetic-world
  hermetic-world?
  with-hermetic-world
  hermetic-world-audit-active-slices
  hermetic-world-all-slices-hermetic?
  hermetic-world-snapshot
  physical-world-slice-known?
  total-hermetic-world-slice-known?
  hermetic-world-capabilities-sealed?
  TotalHermeticWorldContract
  TotalHermeticWorldCap.
  make-total-hermetic-world
  total-hermetic-world?
  with-total-hermetic-world
  total-hermetic-world-audit-active-slices
  total-hermetic-world-all-slices-hermetic?
  total-hermetic-world-snapshot)

(declare (block) (standard-bindings) (extended-bindings))

(def +physical-world-slice-names+
  '(device.blind-gpu
    host.clock
    host.storage
    host.transport
    host.env
    host.process
    host.telemetry
    host.signal
    host.block-device
    host.wake-pipe
    host.http-server
    host.entropy
    host.console
    host.crypto
    host.ensemble
    host.thread
    host.endpoints-paths))

(def +physical-world-slice-count+ (length +physical-world-slice-names+))

(def +physical-world-slice-set+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t)) +physical-world-slice-names+)
    t))

(def (physical-world-slice-known? sym) => :boolean
  (and (symbol? sym) (hash-key? +physical-world-slice-set+ sym)))

(def (%validate-world-params! who id start-s vpid vcwd vcpus vtot-mb vavail-mb)
  (unless (and (symbol? id) (fx> (string-length (symbol->string id)) 0))
    (error (string-append who ": non-empty symbol id required") id))
  (unless (and (flonum? start-s) (flfinite? start-s) (fl>= start-s 0.0))
    (error (string-append who ": finite non-negative start-clock-s required") start-s))
  (unless (and (fixnum? vpid) (fx> vpid 0))
    (error (string-append who ": positive fixnum pid required") vpid))
  (unless (and (string? vcwd) (fx> (string-length vcwd) 0))
    (error (string-append who ": non-empty string cwd required") vcwd))
  (unless (and (fixnum? vcpus) (fx> vcpus 0))
    (error (string-append who ": positive fixnum cpus required") vcpus))
  (unless (and (fixnum? vtot-mb) (fx> vtot-mb 0))
    (error (string-append who ": positive fixnum total-mb required") vtot-mb))
  (unless (and (fixnum? vavail-mb) (fx>= vavail-mb 0) (fx<= vavail-mb vtot-mb))
    (error (string-append who ": avail-mb must be within [0, total-mb]") vavail-mb)))

(define-type HermeticWorldContract
  (.mix (Record blind-gpu:       [ProcedureType]
                clock:           [ProcedureType]
                storage:         [ProcedureType]
                transport:       [ProcedureType]
                env:             [ProcedureType]
                process:         [ProcedureType]
                telemetry:       [ProcedureType]
                signal:          [ProcedureType]
                block-device:    [ProcedureType]
                wake-pipe:       [ProcedureType]
                http-server:     [ProcedureType]
                entropy:         [ProcedureType]
                console:         [ProcedureType]
                crypto:          [ProcedureType]
                ensemble:        [ProcedureType]
                thread:          [ProcedureType]
                endpoints-paths: [ProcedureType])
        CapabilitySliceContract))

(.def (HermeticWorldCap. self [CapabilitySliceBase.])
  feature-name: 'hermetic-world-capability
  slice-name:   'world.hermetic
  .contract:    HermeticWorldContract)

(def (make-hermetic-world
       (id : :symbol := 'hermetic-world)
       blind-gpu:    (%gpu #f)
       clock:        (%clk #f)
       storage:      (%sto #f)
       transport:    (%trn #f)
       env:          (%env #f)
       process:      (%prc #f)
       telemetry:    (%tel #f)
       signal:       (%sig #f)
       block-device: (%blk #f)
       wake-pipe:    (%wkp #f)
       http-server:  (%htp #f)
       entropy:      (%ent #f)
       console:      (%con #f)
       crypto:       (%cry #f)
       ensemble:        (%ens #f)
       thread:          (%thr #f)
       endpoints-paths: (%ep  #f)
       ;; Convenience defaults for common single-call sandbox overrides:
       start-clock-s: (start-s : :flonum := 1000.0)
       env-entries:   (env-alist : :list := '())
       vfs-entries:   (vfs-alist : :list := '())
       stdin-lines:   (stdin-ls  : :list := '())
       pid:           (vpid      : :fixnum := 4242)
       cwd:           (vcwd      : :string := "/hermetic")
       argv:          (vargv     : :list := '("kontinuum-hermetic"))
       os-kind:       (vos-kind  : :symbol := 'portable)
       cpus:          (vcpus     : :fixnum := 8)
       total-mb:      (vtot-mb   : :fixnum := 32768)
       avail-mb:      (vavail-mb : :fixnum := 16384)
       entropy-seed:  (vseed     : :integer := #x517cc1b727220a95))
  (%validate-world-params! "make-hermetic-world" id start-s vpid vcwd vcpus vtot-mb vavail-mb)
  (let ((c-gpu (or %gpu (make-hermetic-blind-gpu-device-capability)))
        (c-clk (or %clk (make-virtual-host-clock-capability start-s 0.0)))
        (c-sto (or %sto (make-hermetic-host-storage-capability vfs-alist cwd: vcwd)))
        (c-trn (or %trn (make-hermetic-host-transport-capability)))
        (c-env (or %env (make-hermetic-host-env-capability 'hermetic-world-env env-alist)))
        (c-prc (or %prc (make-hermetic-host-process-capability 'hermetic-world-proc pid: vpid cwd: vcwd argv: vargv)))
        (c-tel (or %tel (make-hermetic-host-os-telemetry-capability
                          'hermetic-world-telemetry
                          os-kind: vos-kind processor-count: vcpus
                          total-mb: vtot-mb avail-mb: vavail-mb)))
        (c-sig (or %sig (make-hermetic-host-signal-capability)))
        (c-blk (or %blk (make-hermetic-host-block-device-capability)))
        (c-wkp (or %wkp (make-hermetic-host-wake-pipe-capability)))
        (c-htp (or %htp (make-hermetic-host-http-server-capability)))
        (c-ent (or %ent (make-hermetic-host-entropy-capability vseed)))
        (c-con (or %con (make-hermetic-host-console-capability 'hermetic-world-console stdin-lines: stdin-ls)))
        (c-cry (or %cry (make-hermetic-host-crypto-capability)))
        (c-ens (or %ens (make-hermetic-host-ensemble-capability)))
        (c-thr (or %thr (make-hermetic-host-thread-capability 'hermetic-world-thread)))
        (c-ep  (or %ep  (make-hermetic-host-endpoints-and-paths-capability 'hermetic-world-endpoints-paths))))
    (let ((w (.mix (.o provider-id:     id
                       registered?:     #t
                       blind-gpu:       (lambda () c-gpu)
                       clock:           (lambda () c-clk)
                       storage:         (lambda () c-sto)
                       transport:       (lambda () c-trn)
                       env:             (lambda () c-env)
                       process:         (lambda () c-prc)
                       telemetry:       (lambda () c-tel)
                       signal:          (lambda () c-sig)
                       block-device:    (lambda () c-blk)
                       wake-pipe:       (lambda () c-wkp)
                       http-server:     (lambda () c-htp)
                       entropy:         (lambda () c-ent)
                       console:         (lambda () c-con)
                       crypto:          (lambda () c-cry)
                       ensemble:        (lambda () c-ens)
                       thread:          (lambda () c-thr)
                       endpoints-paths: (lambda () c-ep))
                   HermeticWorldCap.)))
      (materialize-capability-slice! w)
      w)))

(def (hermetic-world? x) => :boolean
  (capability-slice-instance? x HermeticWorldCap.))

;; Atomically binds all 17 orthogonal physical-world capability slices in exact
;; LIFO `dynamic-wind` order and restores all 17 slices on return or exception.
(def (with-hermetic-world world thunk)
  (unless (hermetic-world? world)
    (error "with-hermetic-world: expected HermeticWorldCap." world))
  (unless (procedure? thunk)
    (error "with-hermetic-world: expected procedure thunk" thunk))
  (with-blind-gpu-device-capability ((.@ world blind-gpu))
    (lambda ()
      (with-host-clock-capability ((.@ world clock))
        (lambda ()
          (with-host-storage-capability ((.@ world storage))
            (lambda ()
              (with-host-transport-capability ((.@ world transport))
                (lambda ()
                  (with-host-env-capability ((.@ world env))
                    (lambda ()
                      (with-host-process-capability ((.@ world process))
                        (lambda ()
                          (with-host-os-telemetry-capability ((.@ world telemetry))
                            (lambda ()
                              (with-host-signal-capability ((.@ world signal))
                                (lambda ()
                                  (with-host-block-device-capability ((.@ world block-device))
                                    (lambda ()
                                      (with-host-wake-pipe-capability ((.@ world wake-pipe))
                                        (lambda ()
                                          (with-host-http-server-capability ((.@ world http-server))
                                            (lambda ()
                                              (with-host-entropy-capability ((.@ world entropy))
                                                (lambda ()
                                                  (with-host-console-capability ((.@ world console))
                                                    (lambda ()
                                                      (with-host-crypto-capability ((.@ world crypto))
                                                        (lambda ()
                                                          (with-host-ensemble-capability ((.@ world ensemble))
                                                            (lambda ()
                                                              (with-host-thread-capability ((.@ world thread))
                                                                (lambda ()
                                                                  (with-host-endpoints-and-paths-capability ((.@ world endpoints-paths))
                                                                    thunk))))))))))))))))))))))))))))))))))

(def (%slice-provider-id slice-name) => :symbol
  (let ((c (active-capability-slice slice-name)))
    (if c
      (let ((id (.@ c provider-id)))
        (if (symbol? id) (:- id :symbol) 'unknown))
      'unregistered)))

(def (hermetic-world-audit-active-slices) => :list
  (map (lambda (s) (cons s (%slice-provider-id s)))
       +physical-world-slice-names+))

(def (hermetic-world-all-slices-hermetic? world) => :boolean
  (and (hermetic-world? world)
       (eq? (active-capability-slice 'device.blind-gpu)  ((.@ world blind-gpu)))
       (eq? (active-capability-slice 'host.clock)        ((.@ world clock)))
       (eq? (active-capability-slice 'host.storage)      ((.@ world storage)))
       (eq? (active-capability-slice 'host.transport)    ((.@ world transport)))
       (eq? (active-capability-slice 'host.env)          ((.@ world env)))
       (eq? (active-capability-slice 'host.process)      ((.@ world process)))
       (eq? (active-capability-slice 'host.telemetry)    ((.@ world telemetry)))
       (eq? (active-capability-slice 'host.signal)       ((.@ world signal)))
       (eq? (active-capability-slice 'host.block-device) ((.@ world block-device)))
       (eq? (active-capability-slice 'host.wake-pipe)    ((.@ world wake-pipe)))
       (eq? (active-capability-slice 'host.http-server)  ((.@ world http-server)))
       (eq? (active-capability-slice 'host.entropy)      ((.@ world entropy)))
       (eq? (active-capability-slice 'host.console)      ((.@ world console)))
       (eq? (active-capability-slice 'host.crypto)       ((.@ world crypto)))
       (eq? (active-capability-slice 'host.ensemble)        ((.@ world ensemble)))
       (eq? (active-capability-slice 'host.thread)          ((.@ world thread)))
       (eq? (active-capability-slice 'host.endpoints-paths) ((.@ world endpoints-paths)))))

(def (hermetic-world-snapshot world) => :list
  (unless (hermetic-world? world)
    (error "hermetic-world-snapshot: expected HermeticWorldCap." world))
  (list (cons 'world-id          (.@ world provider-id))
        (cons 'all-physical-hermetic? (hermetic-world-all-slices-hermetic? world))
        (cons 'clock-now-s       (host-clock-now-s))
        (cons 'os-kind           (host-os-port-kind))
        (cons 'cpus              (host-os-port-processor-count))
        (cons 'pid               (host-process-current-pid))
        (cons 'cwd               (host-process-current-directory))
        (cons 'thread-id         (host-thread-current-id))
        (cons 'cache-root        (host-cache-root))
        (cons 'loopback          (host-default-loopback-address))
        (cons 'gpu-stats         (hermetic-blind-gpu-stats ((.@ world blind-gpu))))
        (cons 'crypto-ops        (hermetic-host-crypto-op-count ((.@ world crypto))))
        (cons 'stdout-text       (hermetic-host-console-stdout-text ((.@ world console))))
        (cons 'stderr-text       (hermetic-host-console-stderr-text ((.@ world console))))
        (cons 'active-slices     (hermetic-world-audit-active-slices))))

;;; =========================================================================
;;; Unified 27-Slice Total Hermetic World (17 Physical + 8 Substrate Control
;;; + 2 Substrate Host-Probe & ISA Capability Slices)
;;; =========================================================================

(def +total-hermetic-world-slice-names+
  (append +physical-world-slice-names+
          +substrate-port-slice-names+
          '(substrate.host-os-probe-port
            substrate.isa-caps-port)))

(def +total-hermetic-world-slice-count+ (length +total-hermetic-world-slice-names+))

(def +total-hermetic-world-slice-set+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t)) +total-hermetic-world-slice-names+)
    t))

(def (total-hermetic-world-slice-known? sym) => :boolean
  (and (symbol? sym) (hash-key? +total-hermetic-world-slice-set+ sym)))

(define-type TotalHermeticWorldContract
  (.mix (Record physical-world:  [ProcedureType]
                substrate-ports: [ProcedureType]
                host-os-probe:   [ProcedureType]
                isa-caps:        [ProcedureType])
        CapabilitySliceContract))

(.def (TotalHermeticWorldCap. self [CapabilitySliceBase.])
  feature-name: 'total-hermetic-world-capability
  slice-name:   'world.total-hermetic
  .contract:    TotalHermeticWorldContract)

(def (make-total-hermetic-world
       (id : :symbol := 'total-hermetic-world)
       physical-world:  (%phys #f)
       substrate-ports: (%sub  #f)
       host-os-probe:   (%prb  #f)
       isa-caps:        (%isa  #f)
       start-clock-s:   (start-s   : :flonum  := 1000.0)
       env-entries:     (env-alist : :list    := '())
       vfs-entries:     (vfs-alist : :list    := '())
       stdin-lines:     (stdin-ls  : :list    := '())
       pid:             (vpid      : :fixnum  := 4242)
       cwd:             (vcwd      : :string  := "/hermetic")
       argv:            (vargv     : :list    := '("kontinuum-hermetic"))
       os-kind:         (vos-kind  : :symbol  := 'portable)
       cpus:            (vcpus     : :fixnum  := 8)
       total-mb:        (vtot-mb   : :fixnum  := 32768)
       avail-mb:        (vavail-mb : :fixnum  := 16384)
       entropy-seed:    (vseed     : :integer := #x517cc1b727220a95)
       isa-mask:        (visa-mask : :fixnum  := #xFFFFFFFF))
  (%validate-world-params! "make-total-hermetic-world" id start-s vpid vcwd vcpus vtot-mb vavail-mb)
  (let ((w-phys (or %phys (make-hermetic-world
                            'hermetic-world
                            start-clock-s: start-s
                            env-entries:   env-alist
                            vfs-entries:   vfs-alist
                            stdin-lines:   stdin-ls
                            pid:           vpid
                            cwd:           vcwd
                            argv:          vargv
                            os-kind:       vos-kind
                            cpus:          vcpus
                            total-mb:      vtot-mb
                            avail-mb:      vavail-mb
                            entropy-seed:  vseed)))
        (w-sub  (or %sub (make-hermetic-substrate-ports id: 'hermetic-substrate-ports)))
        (w-prb  (or %prb (make-hermetic-host-os-probe-port
                           'hermetic-host-os-probe-port
                           os-kind:  vos-kind
                           cpus:     vcpus
                           total-mb: vtot-mb
                           avail-mb: vavail-mb)))
        (w-isa  (or %isa (make-hermetic-substrate-isa-caps-port
                           'hermetic-substrate-isa-caps-port
                           isa-mask:     visa-mask
                           pool-threads: vcpus))))
    (let ((tw (.mix (.o provider-id:     id
                        registered?:     #t
                        physical-world:  (lambda () w-phys)
                        substrate-ports: (lambda () w-sub)
                        host-os-probe:   (lambda () w-prb)
                        isa-caps:        (lambda () w-isa))
                    TotalHermeticWorldCap.)))
      (materialize-capability-slice! tw)
      tw)))

(def (total-hermetic-world? x) => :boolean
  (capability-slice-instance? x TotalHermeticWorldCap.))

;; Atomically binds ALL 27 orthogonal slices (17 physical + 8 substrate-control
;; + 2 substrate host-probe/ISA) with exact LIFO `dynamic-wind` unwind.
(def (with-total-hermetic-world tw thunk)
  (unless (total-hermetic-world? tw)
    (error "with-total-hermetic-world: expected TotalHermeticWorldCap." tw))
  (unless (procedure? thunk)
    (error "with-total-hermetic-world: expected procedure thunk" thunk))
  (with-hermetic-world ((.@ tw physical-world))
    (lambda ()
      (with-hermetic-substrate-ports ((.@ tw substrate-ports))
        (lambda ()
          (with-host-os-probe-port-capability ((.@ tw host-os-probe))
            (lambda ()
              (with-substrate-isa-caps-port-capability ((.@ tw isa-caps))
                thunk))))))))

(def (total-hermetic-world-audit-active-slices) => :list
  (map (lambda (s) (cons s (%slice-provider-id s)))
       +total-hermetic-world-slice-names+))

(def (total-hermetic-world-all-slices-hermetic? tw) => :boolean
  (and (total-hermetic-world? tw)
       (hermetic-world-all-slices-hermetic? ((.@ tw physical-world)))
       (substrate-ports-all-hermetic?)
       (eq? (active-capability-slice 'substrate.host-os-probe-port) ((.@ tw host-os-probe)))
       (eq? (active-capability-slice 'substrate.isa-caps-port)      ((.@ tw isa-caps)))))

(def (total-hermetic-world-snapshot tw) => :list
  (unless (total-hermetic-world? tw)
    (error "total-hermetic-world-snapshot: expected TotalHermeticWorldCap." tw))
  (list (cons 'world-id          (.@ tw provider-id))
        (cons 'all-hermetic?     (total-hermetic-world-all-slices-hermetic? tw))
        (cons 'slice-count       +total-hermetic-world-slice-count+)
        (cons 'physical-snapshot (hermetic-world-snapshot ((.@ tw physical-world))))
        (cons 'host-ram-mb       (host-hw-ram-mb))
        (cons 'isa-pool-threads  (substrate-caps-pool-threads (active-substrate-caps)))
        (cons 'active-slices     (total-hermetic-world-audit-active-slices))))

(for-each materialize-capability-slice! (list HermeticWorldCap. TotalHermeticWorldCap.))

(def (hermetic-world-capabilities-sealed?) => :boolean
  (and (fx= +physical-world-slice-count+ 17)
       (fx= +total-hermetic-world-slice-count+ 27)
       (fx= (hash-length +physical-world-slice-set+) 17)
       (fx= (hash-length +total-hermetic-world-slice-set+) 27)
       (eq? (.@ HermeticWorldCap. slice-name) 'world.hermetic)
       (eq? (.@ TotalHermeticWorldCap. slice-name) 'world.total-hermetic)))
