;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host OS Probe Capability Port
;;; (`std/contracts/host-os-probe-port-capability.ss`).
;;;
;;; Decouples all `runtime/` control planes (`runtime/concurrency/`,
;;; `runtime/decode/`, `runtime/emmu-kv/`, `runtime/residency/`,
;;; `runtime/wave-compiler/`) from direct imports of physical OS probing
;;; (`runtime/substrate-actuators/host-os-probe.ss`), eliminating every
;;; non-substrate import of `host-os-probe` in one shot.
;;;
;;; Single Source of Truth for `host-memory-telemetry` and wait-free POO slice
;;; `substrate.host-os-probe-port` (`HostOsProbePortCap.`), with a 100%
;;; pure-Scheme deterministic hermetic provider that performs ZERO OS forks,
;;; ZERO `vm_stat`/`sysctl`/`ps`, and ZERO `/proc` reads.
;;;
;;; Proven in `dev/proofs/lean/TotalRuntimeHostProbeAndIsaDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix .call)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss"
        "host-os-port-capability.ss")

(export (struct-out host-memory-telemetry)
        host-probe-pressure-level-valid?
        host-probe-power-of-two?
        host-memory-telemetry-valid?
        HostOsProbePortContract
        HostOsProbePortCap.
        make-host-os-probe-port-capability
        make-hermetic-host-os-probe-port
        host-os-probe-port-capability?
        register-host-os-probe-port-capability!
        unregister-host-os-probe-port-capability!
        active-host-os-probe-port-capability
        with-host-os-probe-port-capability
        host-os-telemetry-u64!
        host-os-process-rss-bytes
        host-os-silicon-lane-qos
        host-os-set-memory-probe-override!
        host-os-set-detailed-probe-override!
        host-os-detailed-memory-telemetry
        host-os-memory-headroom-snapshot
        host-avail-ram
        host-os-pressure!
        host-apply-tdp-qos-self!
        host-probe-uma-headroom!
        host-backend-kind
        host-hw-pcore-count
        host-hw-ecore-count
        host-hw-total-cores
        host-hw-ram-mb
        host-hw-available-ram-bytes
        host-hw-vm-pressure-level
        host-hw-cacheline-bytes
        host-hw-l2-cache-kb
        host-process-rss-kb
        host-process-peak-rss-kb
        host-process-majflt
        czw-cap-mask
        e2e-cap-mask
        tpr-cap-mask
        erw-cap-mask)

(declare (block) (standard-bindings) (extended-bindings))

;; Sealed cross-platform physical memory, compressor, swap-velocity & hardware
;; topology record (Single Source of Truth; zero `Any`, zero FFI).
(defstruct host-memory-telemetry
  ((total-ram-mib           : :fixnum)
   (zero-swap-avail-mib     : :fixnum)
   (effective-avail-mib     : :fixnum)
   (wired-mib               : :fixnum)
   (compressor-mib          : :fixnum)
   (file-backed-mib         : :fixnum)
   (anon-mib                : :fixnum)
   (swap-total-mib          : :fixnum)
   (swap-used-mib           : :fixnum)
   (kernel-pressure-level   : :fixnum)   ;; 0=nominal, 1=warn, 2=critical
   (kernel-free-pct         : :fixnum)   ;; 0..100
   (gpu-working-set-cap-mib : :fixnum)
   (swapout-pages-per-s     : :fixnum)
   (pageout-pages-per-s     : :fixnum)
   (decompress-pages-per-s  : :fixnum)
   (avail-burn-mib-per-s    : :fixnum)
   (ncpu                    : :fixnum)
   (pcores                  : :fixnum)
   (ecores                  : :fixnum)
   (unified-memory?         : :boolean))
  id: tao3k/kontinuum#host-memory-telemetry
  transparent: #t
  final: #t)

(define-type HostOsProbePortContract
  (.mix (Record telemetry-u64!:               [ProcedureType]
                process-rss-bytes:            [ProcedureType]
                silicon-lane-qos:             [ProcedureType]
                detailed-memory-telemetry:    [ProcedureType]
                memory-headroom-snapshot:     [ProcedureType]
                set-memory-probe-override!:   [ProcedureType]
                set-detailed-probe-override!: [ProcedureType]
                os-kind:                      [ProcedureType])
        CapabilitySliceContract))

(.def (HostOsProbePortCap. self [CapabilitySliceBase.])
  feature-name: 'host-os-probe-port-capability
  slice-name:   'substrate.host-os-probe-port
  .contract:    HostOsProbePortContract)

(def (make-host-os-probe-port-capability
       (id : :symbol)
       %telemetry-u64!
       %process-rss-bytes
       %silicon-lane-qos
       %detailed-memory-telemetry
       %memory-headroom-snapshot
       %set-memory-probe-override!
       %set-detailed-probe-override!
       (%os-kind #f))
  (let* ((os-fn (or %os-kind host-os-port-kind))
         (cap (.mix (.o provider-id:                  id
                        registered?:                  #t
                        telemetry-u64!:               %telemetry-u64!
                        process-rss-bytes:            %process-rss-bytes
                        silicon-lane-qos:             %silicon-lane-qos
                        detailed-memory-telemetry:    %detailed-memory-telemetry
                        memory-headroom-snapshot:     %memory-headroom-snapshot
                        set-memory-probe-override!:   %set-memory-probe-override!
                        set-detailed-probe-override!: %set-detailed-probe-override!
                        os-kind:                      os-fn)
                    HostOsProbePortCap.)))
    (.call cap .validate!)
    cap))

(def (%default-gpu-cap-mib (ram-mb : :fixnum)) => :fixnum
  (let ((r (fxmax 0 ram-mb)))
    (if (fx<= r 36864)
      (fxquotient (fx* r 2) 3)
      (fxquotient (fx* r 3) 4))))

(def (host-probe-pressure-level-valid? lvl) => :boolean
  (if (and (fixnum? lvl) (fx>= lvl 0) (fx<= lvl 2)) #t #f))

(def (host-probe-power-of-two? n) => :boolean
  (if (and (fixnum? n) (fx> n 0) (fx= (fxand n (fx- n 1)) 0)) #t #f))

(def (host-memory-telemetry-valid? t) => :boolean
  (if (and (host-memory-telemetry? t)
           (let ((tot  (host-memory-telemetry-total-ram-mib t))
                 (zsa  (host-memory-telemetry-zero-swap-avail-mib t))
                 (eff  (host-memory-telemetry-effective-avail-mib t))
                 (wir  (host-memory-telemetry-wired-mib t))
                 (cmp  (host-memory-telemetry-compressor-mib t))
                 (fil  (host-memory-telemetry-file-backed-mib t))
                 (ano  (host-memory-telemetry-anon-mib t))
                 (swt  (host-memory-telemetry-swap-total-mib t))
                 (swu  (host-memory-telemetry-swap-used-mib t))
                 (lvl  (host-memory-telemetry-kernel-pressure-level t))
                 (pct  (host-memory-telemetry-kernel-free-pct t))
                 (gcap (host-memory-telemetry-gpu-working-set-cap-mib t))
                 (nc   (host-memory-telemetry-ncpu t))
                 (pc   (host-memory-telemetry-pcores t))
                 (ec   (host-memory-telemetry-ecores t)))
             (and (fixnum? tot) (fx>= tot 0)
                  (fixnum? zsa) (fx>= zsa 0) (fx<= zsa tot)
                  (fixnum? eff) (fx>= eff 0) (fx<= eff tot)
                  (fixnum? wir) (fx>= wir 0)
                  (fixnum? cmp) (fx>= cmp 0)
                  (fixnum? fil) (fx>= fil 0)
                  (fixnum? ano) (fx>= ano 0)
                  (fixnum? swt) (fx>= swt 0)
                  (fixnum? swu) (fx>= swu 0) (fx<= swu swt)
                  (host-probe-pressure-level-valid? lvl)
                  (fixnum? pct) (fx>= pct 0) (fx<= pct 100)
                  (fixnum? gcap) (fx>= gcap 0)
                  (fixnum? nc) (fx>= nc 1)
                  (fixnum? pc) (fx>= pc 0) (fx<= pc nc)
                  (fixnum? ec) (fx>= ec 0) (fx<= (fx+ pc ec) nc)
                  (boolean? (host-memory-telemetry-unified-memory? t)))))
    #t
    #f))

(def (%clamp-pct avail tot) => :fixnum
  (if (fx<= tot 0)
    0
    (fxmax 0 (fxmin 100 (quotient (* (fxmax 0 avail) 100) tot)))))

(def (%check-opt-nonneg-fx name val)
  (when val
    (unless (and (fixnum? val) (fx>= val 0))
      (error "make-hermetic-host-os-probe-port: expected non-negative fixnum" name val))))

;; 100% pure-Scheme deterministic hermetic host-os-probe provider.
;; When optional numeric/symbol slots are `#f`, dynamically reads from active
;; Tier-1 `HostOsTelemetryCap.` so `with-hermetic-world` overrides flow through
;; automatically with ZERO OS forks or `/proc` reads.
(def (make-hermetic-host-os-probe-port
       (id : :symbol := 'hermetic-host-os-probe-port)
       os-kind:         (%os-kind #f)
       cpus:            (%cpus #f)
       pcores:          (%pcores #f)
       ecores:          (%ecores #f)
       total-mb:        (%total-mb #f)
       avail-mb:        (%avail-mb #f)
       pressure-level:  (%pres-lvl #f)
       rss-kb:          (%rss-kb #f)
       peak-rss-kb:     (%peak-rss-kb #f)
       majflt:          (%majflt 0)
       cacheline-bytes: (%cl-b 128)
       l2-cache-kb:     (%l2-kb 4096)
       page-bytes:      (%page-b #f)
       wired-mb:        (%wired-mb 0)
       compressor-mb:   (%comp-mb 0)
       file-backed-mb:  (%file-mb 0)
       anon-mb:         (%anon-mb 0)
       swap-total-mb:   (%swap-tot 0)
       swap-used-mb:    (%swap-used 0)
       gpu-cap-mb:      (%gpu-cap #f)
       unified-memory?: (%uma? #f))
  (when %os-kind
    (unless (symbol? %os-kind)
      (error "make-hermetic-host-os-probe-port: os-kind must be #f or symbol" %os-kind)))
  (when %cpus
    (unless (and (fixnum? %cpus) (fx>= %cpus 1))
      (error "make-hermetic-host-os-probe-port: cpus must be >= 1" %cpus)))
  (%check-opt-nonneg-fx 'pcores %pcores)
  (%check-opt-nonneg-fx 'ecores %ecores)
  (when (and (fixnum? %cpus) (fixnum? %pcores) (fx> %pcores %cpus))
    (error "make-hermetic-host-os-probe-port: pcores exceeds cpus" %pcores %cpus))
  (when (and (fixnum? %cpus) (fixnum? %pcores) (fixnum? %ecores) (fx> (fx+ %pcores %ecores) %cpus))
    (error "make-hermetic-host-os-probe-port: pcores + ecores exceeds cpus" %pcores %ecores %cpus))
  (%check-opt-nonneg-fx 'total-mb %total-mb)
  (%check-opt-nonneg-fx 'avail-mb %avail-mb)
  (when (and (fixnum? %total-mb) (fixnum? %avail-mb) (fx> %avail-mb %total-mb))
    (error "make-hermetic-host-os-probe-port: avail-mb exceeds total-mb" %avail-mb %total-mb))
  (when %pres-lvl
    (unless (host-probe-pressure-level-valid? %pres-lvl)
      (error "make-hermetic-host-os-probe-port: pressure-level must be 0, 1, or 2" %pres-lvl)))
  (%check-opt-nonneg-fx 'rss-kb %rss-kb)
  (%check-opt-nonneg-fx 'peak-rss-kb %peak-rss-kb)
  (when (and (fixnum? %rss-kb) (fixnum? %peak-rss-kb) (fx> %rss-kb %peak-rss-kb))
    (error "make-hermetic-host-os-probe-port: rss-kb exceeds peak-rss-kb" %rss-kb %peak-rss-kb))
  (%check-opt-nonneg-fx 'majflt %majflt)
  (unless (host-probe-power-of-two? %cl-b)
    (error "make-hermetic-host-os-probe-port: cacheline-bytes must be a positive power of two" %cl-b))
  (%check-opt-nonneg-fx 'l2-cache-kb %l2-kb)
  (when %page-b
    (unless (host-probe-power-of-two? %page-b)
      (error "make-hermetic-host-os-probe-port: page-bytes must be a positive power of two" %page-b)))
  (%check-opt-nonneg-fx 'wired-mb %wired-mb)
  (%check-opt-nonneg-fx 'compressor-mb %comp-mb)
  (%check-opt-nonneg-fx 'file-backed-mb %file-mb)
  (%check-opt-nonneg-fx 'anon-mb %anon-mb)
  (%check-opt-nonneg-fx 'swap-total-mb %swap-tot)
  (%check-opt-nonneg-fx 'swap-used-mb %swap-used)
  (when (fx> %swap-used %swap-tot)
    (error "make-hermetic-host-os-probe-port: swap-used-mb exceeds swap-total-mb" %swap-used %swap-tot))
  (%check-opt-nonneg-fx 'gpu-cap-mb %gpu-cap)
  (let ((mem-ov-box (make-atomic-box #f))
        (det-ov-box (make-atomic-box #f))
        (qos-box    (make-atomic-box #x19)))
    (def (resolve-os-kind)
      (if (symbol? %os-kind) %os-kind (host-os-port-kind)))
    (def (resolve-mem)
      (if (and (fixnum? %total-mb) (fixnum? %avail-mb))
        (values %total-mb (fxmin %total-mb %avail-mb))
        (let-values (((t a) (host-os-port-memory-headroom-mb)))
          (let* ((tot   (fxmax 0 (if (fixnum? %total-mb) %total-mb t)))
                 (avail (fxmax 0 (fxmin tot (if (fixnum? %avail-mb) %avail-mb a)))))
            (values tot avail)))))
    (def (resolve-cpus)
      (let* ((nc (if (fixnum? %cpus) (fxmax 1 %cpus) (fxmax 1 (host-os-port-processor-count))))
             (pc (fxmin nc (if (fixnum? %pcores) %pcores nc)))
             (ec (fxmin (fx- nc pc) (if (fixnum? %ecores) %ecores (fxmax 0 (fx- nc pc))))))
        (values nc pc ec)))
    (def (resolve-pres tot avail)
      (if (fixnum? %pres-lvl)
        %pres-lvl
        (let ((pct (%clamp-pct avail tot)))
          (cond ((or (fx<= tot 0) (fx< pct 15)) 2)
                ((fx< pct 25) 1)
                (else 0)))))
    (def (resolve-rss)
      (fxmax 0 (if (fixnum? %rss-kb) %rss-kb (host-os-port-footprint-kb))))
    (def (resolve-page)
      (let ((p (if (fixnum? %page-b) %page-b (host-os-port-page-size))))
        (if (host-probe-power-of-two? p) p 4096)))
    (def (do-telemetry-u64! (outv : :u64vector))
      (let ((n (u64vector-length outv)))
        (if (fx< n 12)
          0
          (let-values (((tot-mb avail-mb) (resolve-mem))
                       ((nc pc ec)        (resolve-cpus)))
            (let* ((osk    (resolve-os-kind))
                   (bk     (if (eq? osk 'macos) 1 0))
                   (pres   (resolve-pres tot-mb avail-mb))
                   (rss    (resolve-rss))
                   (pk     (if (fixnum? %peak-rss-kb) (fxmax rss %peak-rss-kb) rss))
                   (pg     (resolve-page)))
              (u64vector-set! outv 0  bk)
              (u64vector-set! outv 1  pc)
              (u64vector-set! outv 2  ec)
              (u64vector-set! outv 3  nc)
              (u64vector-set! outv 4  tot-mb)
              (u64vector-set! outv 5  (* avail-mb 1048576))
              (u64vector-set! outv 6  pres)
              (u64vector-set! outv 7  %cl-b)
              (u64vector-set! outv 8  %l2-kb)
              (u64vector-set! outv 9  rss)
              (u64vector-set! outv 10 pk)
              (u64vector-set! outv 11 %majflt)
              (when (fx>= n 19)
                (u64vector-set! outv 12 nc)
                (u64vector-set! outv 13 (fxmin 4 pc))
                (u64vector-set! outv 14 (fxmin 4 ec))
                (u64vector-set! outv 15 pg)
                (u64vector-set! outv 16 0)
                (u64vector-set! outv 17 131072)
                (u64vector-set! outv 18 0))
              1)))))
    (def (do-detailed)
      (let ((dov (atomic-box-ref det-ov-box (memory-order acquire))))
        (if (procedure? dov)
          (:- (dov) host-memory-telemetry)
          (let ((mov (atomic-box-ref mem-ov-box (memory-order acquire))))
            (if (procedure? mov)
              (let-values (((raw-tot raw-avail p-sym) (mov))
                           ((nc pc ec)                (resolve-cpus)))
                (let* ((tot   (fxmax 0 raw-tot))
                       (avail (fxmax 0 (fxmin tot raw-avail)))
                       (lvl   (cond ((eq? p-sym 'critical) 2) ((eq? p-sym 'warn) 1) (else 0)))
                       (pct   (%clamp-pct avail tot))
                       (gcap  (if (fixnum? %gpu-cap) %gpu-cap (%default-gpu-cap-mib tot)))
                       (uma?  (if (or %uma? (eq? (resolve-os-kind) 'macos)) #t #f)))
                  (make-host-memory-telemetry
                    tot avail avail %wired-mb %comp-mb %file-mb %anon-mb
                    %swap-tot %swap-used lvl pct gcap 0 0 0 0
                    nc pc ec uma?)))
              (let-values (((tot avail) (resolve-mem))
                           ((nc pc ec)  (resolve-cpus)))
                (let* ((lvl  (resolve-pres tot avail))
                       (pct  (%clamp-pct avail tot))
                       (gcap (if (fixnum? %gpu-cap) %gpu-cap (%default-gpu-cap-mib tot)))
                       (uma? (if (or %uma? (eq? (resolve-os-kind) 'macos)) #t #f)))
                  (make-host-memory-telemetry
                    tot avail avail %wired-mb %comp-mb %file-mb %anon-mb
                    %swap-tot %swap-used lvl pct gcap 0 0 0 0
                    nc pc ec uma?))))))))
    (def (do-headroom)
      (let ((ov (atomic-box-ref mem-ov-box (memory-order acquire))))
        (if (procedure? ov)
          (ov)
          (let-values (((tot avail) (resolve-mem)))
            (let* ((lvl   (resolve-pres tot avail))
                   (pct   (%clamp-pct avail tot))
                   (p-sym (cond ((or (fx<= tot 0) (fx>= lvl 2) (fx< pct 15)) 'critical)
                                ((or (fx= lvl 1) (fx< pct 25))               'warn)
                                (else                                        'nominal))))
              (values tot avail p-sym))))))
    (def (do-rss-bytes (pid : :fixnum))
      (if (fx<= pid 0)
        0
        (* (resolve-rss) 1024)))
    (def (do-qos (op : :fixnum)) => :fixnum
      (if (fx< op 0)
        (:- (atomic-box-ref qos-box (memory-order acquire)) :fixnum)
        (let ((qc (cond ((fx= op 0) #x21) ((fx= op 1) #x09) (else #x19))))
          (atomic-box-swap! qos-box qc (memory-order acquire-release))
          1)))
    (make-host-os-probe-port-capability
      id
      do-telemetry-u64!
      do-rss-bytes
      do-qos
      do-detailed
      do-headroom
      (lambda (fn)
        (unless (or (not fn) (procedure? fn))
          (error "host-os-set-memory-probe-override!: expected #f or procedure" fn))
        (atomic-box-set! mem-ov-box fn (memory-order release))
        (void))
      (lambda (fn)
        (unless (or (not fn) (procedure? fn))
          (error "host-os-set-detailed-probe-override!: expected #f or procedure" fn))
        (atomic-box-set! det-ov-box fn (memory-order release))
        (void))
      resolve-os-kind)))

(def %default-hermetic-host-os-probe-port
  (make-hermetic-host-os-probe-port 'default-hermetic-host-os-probe-port))

(def (host-os-probe-port-capability? x) => :boolean
  (capability-slice-instance? x HostOsProbePortCap.))

(def (register-host-os-probe-port-capability! cap)
  (unless (host-os-probe-port-capability? cap)
    (error "register-host-os-probe-port-capability!: expected HostOsProbePortCap." cap))
  (register-capability-slice! 'substrate.host-os-probe-port cap))

(def (unregister-host-os-probe-port-capability!)
  (unregister-capability-slice! 'substrate.host-os-probe-port))

(def (active-host-os-probe-port-capability)
  (or (active-capability-slice 'substrate.host-os-probe-port)
      %default-hermetic-host-os-probe-port))

(def (with-host-os-probe-port-capability cap thunk)
  (unless (host-os-probe-port-capability? cap)
    (error "with-host-os-probe-port-capability: expected HostOsProbePortCap." cap))
  (with-capability-slice 'substrate.host-os-probe-port cap thunk))

;;; =========================================================================
;;; Public Tier-1 Host-OS-Probe Port Facade (27 canonical operations)
;;; =========================================================================

(def (host-os-telemetry-u64! (outv : :u64vector))
  ((.@ (active-host-os-probe-port-capability) telemetry-u64!) outv))

(def (host-os-process-rss-bytes (pid : :fixnum))
  ((.@ (active-host-os-probe-port-capability) process-rss-bytes) pid))

(def (host-os-silicon-lane-qos (op : :fixnum)) => :fixnum
  (:- ((.@ (active-host-os-probe-port-capability) silicon-lane-qos) op) :fixnum))

(def (host-os-set-memory-probe-override! fn) => :void
  ((.@ (active-host-os-probe-port-capability) set-memory-probe-override!) fn)
  (void))

(def (host-os-set-detailed-probe-override! fn) => :void
  ((.@ (active-host-os-probe-port-capability) set-detailed-probe-override!) fn)
  (void))

(def (host-os-detailed-memory-telemetry) => host-memory-telemetry
  (:- ((.@ (active-host-os-probe-port-capability) detailed-memory-telemetry))
      host-memory-telemetry))

(def (host-os-memory-headroom-snapshot)
  ((.@ (active-host-os-probe-port-capability) memory-headroom-snapshot)))

(def (%host-probe-tel (idx : :fixnum))
  (let ((buf (make-u64vector 12 0)))
    (host-os-telemetry-u64! buf)
    (u64vector-ref buf idx)))

(def (host-backend-kind)           (%host-probe-tel 0))
(def (host-hw-pcore-count)         (%host-probe-tel 1))
(def (host-hw-ecore-count)         (%host-probe-tel 2))
(def (host-hw-total-cores)         (%host-probe-tel 3))
(def (host-hw-ram-mb)              (%host-probe-tel 4))
(def (host-hw-available-ram-bytes) (%host-probe-tel 5))
(def (host-hw-vm-pressure-level)   (%host-probe-tel 6))
(def (host-hw-cacheline-bytes)     (%host-probe-tel 7))
(def (host-hw-l2-cache-kb)         (%host-probe-tel 8))
(def (host-process-rss-kb)         (%host-probe-tel 9))
(def (host-process-peak-rss-kb)    (%host-probe-tel 10))
(def (host-process-majflt)         (%host-probe-tel 11))

(def (host-avail-ram)
  (%host-probe-tel 5))

(def (host-os-pressure! (out-u32-2 : :u32vector))
  (unless (fx>= (u32vector-length out-u32-2) 2)
    (error "host-os-pressure!: output u32vector must have length >= 2"
           (u32vector-length out-u32-2)))
  (let ((buf (make-u64vector 12 0)))
    (host-os-telemetry-u64! buf)
    (let* ((total-b (* (u64vector-ref buf 4) 1048576))
           (avail-b (u64vector-ref buf 5))
           (lvl     (fxmax 0 (fxmin 2 (u64vector-ref buf 6))))
           (pct     (if (> total-b 0) (inexact->exact (floor (* 100.0 (/ avail-b total-b)))) 0)))
      (u32vector-set! out-u32-2 0 lvl)
      (u32vector-set! out-u32-2 1 (fxmax 0 (fxmin 100 pct)))
      1)))

(def (host-apply-tdp-qos-self! (lane : :fixnum))
  (host-os-silicon-lane-qos lane))

(def (host-probe-uma-headroom! (out-u32-3 : :u32vector))
  (unless (fx>= (u32vector-length out-u32-3) 3)
    (error "host-probe-uma-headroom!: output u32vector must have length >= 3"
           (u32vector-length out-u32-3)))
  (let ((buf (make-u64vector 12 0)))
    (host-os-telemetry-u64! buf)
    (let ((total-mb (u64vector-ref buf 4))
          (avail-mb (quotient (u64vector-ref buf 5) 1048576))
          (lvl      (fxmax 0 (fxmin 2 (u64vector-ref buf 6)))))
      (u32vector-set! out-u32-3 0 avail-mb)
      (u32vector-set! out-u32-3 1 total-mb)
      (u32vector-set! out-u32-3 2 lvl)
      0)))

(def (%active-probe-os-kind) => :symbol
  (let ((k ((.@ (active-host-os-probe-port-capability) os-kind))))
    (if (symbol? k) (:- k :symbol) (host-os-port-kind))))

(def (czw-cap-mask) (if (eq? (%active-probe-os-kind) 'macos) 31 17))
(def (e2e-cap-mask) (if (eq? (%active-probe-os-kind) 'macos) 15 13))
(def (tpr-cap-mask) (if (eq? (%active-probe-os-kind) 'macos) 15 10))
(def (erw-cap-mask) (if (eq? (%active-probe-os-kind) 'macos) 31 13))

(for-each materialize-capability-slice! (list HostOsProbePortCap. %default-hermetic-host-os-probe-port))
