;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Platform HTTP-Plane / Compute-Plane Boundary PBT:
;;;   1. Build-time `assert-pure-scheme-control-plane-boundary!` passes on the
;;;      active workspace with zero vendor-locked filenames in `server/http-plane/`.
;;;   2. Any third-party accelerator backend implementing `DeviceSpanSessionIface`
;;;      (`WaveActuatorIface` + `BatchedWaveActuatorIface`) plugs directly into
;;;      portable dispatch with zero vendor coupling.
;;;   3. Platform-agnostic `DeviceSpanActuatorCollector.` & telemetry snapshot
;;;      record and expose vendor-neutral counters.
;;;   4. `device-graph-span-bridge` unifies `DeviceSpanSessionIface` and
;;;      `StratumWaveActuatorIface` (`device-graph-span-stratum-actuator`), and
;;;      `causal-ir-serving-bridge` re-exports portable `cir-*-via-device!` entrypoints.

(import :std/test
        :std/interface
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/dev/check-actuator-boundary
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/server/continuation-plane/device-span-wave-actuator
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/mcone-wave-driver
        :tao3k/kontinuum/server/continuation-plane/device-graph-span-bridge
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-bridge
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        (rename-in (only-in :tao3k/kontinuum/server/http-plane/objects library-roots) (library-roots http-library-roots))
        (rename-in (only-in :tao3k/kontinuum/server/compute-plane/objects library-roots) (library-roots comp-library-roots))
        (rename-in (only-in :tao3k/kontinuum/server/continuation-plane/objects library-roots) (library-roots cont-library-roots))
        (rename-in (only-in :tao3k/kontinuum/server/scheduler-plane/objects library-roots) (library-roots sched-library-roots)))

(export device-span-interface-boundary-pbt-test)

(defstruct mock-portable-device-session
  ((prompts : :list)
   (first   : :fixnum)
   (eoss    : :list)
   (waves-b : :t))
  final: #t)

(def (%mock-exec-wave! (self : mock-portable-device-session)
                       _sync-s32 _sync-n _draft-s32 draft-n _mcde?)
  (let ((n (if (fixnum? draft-n) draft-n 0)))
    (set-box! (mock-portable-device-session-waves-b self)
              (fx+ 1 (unbox (mock-portable-device-session-waves-b self))))
    (vector (fxmin n 2) 42 60 #f 4096)))

(def (%mock-exec-batched! (self : mock-portable-device-session)
                          _hids _svecs _slens _dvecs _dlens _cmasks batch-n _mflags)
  (let ((bn (fxmax 0 (:- batch-n :fixnum))))
    (set-box! (mock-portable-device-session-waves-b self)
              (fx+ 1 (unbox (mock-portable-device-session-waves-b self))))
    (vector (make-vector bn (vector 0 99 120 #f 1000 200 100)) 8192)))

(implement WaveActuatorIface mock-portable-device-session
  (exec-coalesced-wave! %mock-exec-wave!))

(implement BatchedWaveActuatorIface mock-portable-device-session
  (exec-batched-mcone-wave! %mock-exec-batched!))

(def (%mock-decode-fn _self)
  (lambda (tid) (if (fixnum? tid) (string-append "tok-" (number->string tid)) "")))

(def (%mock-wave-act (self : mock-portable-device-session)) (WaveActuatorIface self))
(def (%mock-batch-act (self : mock-portable-device-session)) (BatchedWaveActuatorIface self))

(implement DeviceSpanSessionIface mock-portable-device-session
  (prompt-tokens    mock-portable-device-session-prompts)
  (first-token      mock-portable-device-session-first)
  (eos-ids          mock-portable-device-session-eoss)
  (decode-piece-fn  %mock-decode-fn)
  (wave-actuator    %mock-wave-act)
  (batched-actuator %mock-batch-act))

(def (%contains-vendor? (s : :string)) => :boolean
  (let ((lc (string-downcase s)))
    (or (and (string-contains lc "metal") #t)
        (and (string-contains lc "cuda") #t)
        (and (string-contains lc "rocm") #t)
        (and (string-contains lc "vulkan") #t)
        (and (string-contains lc "ascend") #t))))

(def device-span-interface-boundary-pbt-test
  (test-suite "Portable HTTP-Plane / Compute-Plane DeviceSpanSessionIface Boundary PBT"

    (test-case "Build-time boundary gate passes and server/http-plane has zero vendor filenames"
      (let ((root (current-directory)))
        (check (void? (assert-pure-scheme-control-plane-boundary! root)) => #t)
        (let ((http-files (directory-files (path-expand "server/http-plane" root))))
          (check (pair? http-files) => #t)
          (for-each
            (lambda (f)
              (when (string-suffix? ".ss" f)
                (check (%contains-vendor? f) => #f)))
            http-files))
        ;; Verify module root manifests reflect clean compute/http split
        (for-each
          (lambda (r) (check (%contains-vendor? r) => #f))
          http-library-roots)
        (check (and (member "causal-ir-serving-executor" http-library-roots) #t) => #t)
        (check (and (member "device-span-wave-actuator" cont-library-roots) #t) => #t)
        (check (and (member "device-graph-span-bridge" cont-library-roots) #t) => #t)
        ;; `device-mcone-wave-driver` and `device-stratum-actuator` converged into `(residency +device-wave-drivers)`
        (check (not (member "device-mcone-wave-driver" comp-library-roots)) => #t)
        (check (not (member "device-stratum-actuator" comp-library-roots)) => #t)
        ;; Verify scheduler-plane zero-legacy epistemic spine manifests
        ;; (`epistemic-slot-slab` converged into `(decode +epistemic-slot-slab)`,
        ;;  `epistemic-bridge-*` and `epistemic-pipeline` converged into `(residency +epistemic-serving-bridge)`)
        (check (not (member "epistemic-slot-slab" sched-library-roots)) => #t)
        (check (not (member "epistemic-bridge-state" sched-library-roots)) => #t)
        (check (not (member "epistemic-bridge-telemetry" sched-library-roots)) => #t)
        (check (not (member "epistemic-bridge" sched-library-roots)) => #t)
        (check (not (member "epistemic-pipeline" sched-library-roots)) => #t)))

    (test-case "Arbitrary vendor-neutral backend plugs into DeviceSpanSessionIface"
      (let* ((waves-b (box 0))
             (raw     (make-mock-portable-device-session '(10 20 30) 30 '(2 3) waves-b))
             (iface   (DeviceSpanSessionIface raw)))
        (check (DeviceSpanSessionIface? iface) => #t)
        (check (DeviceSpanSessionIface-prompt-tokens iface) => '(10 20 30))
        (check (DeviceSpanSessionIface-first-token iface) => 30)
        (check (DeviceSpanSessionIface-eos-ids iface) => '(2 3))
        (let* ((dec (DeviceSpanSessionIface-decode-piece-fn iface))
               (wa  (DeviceSpanSessionIface-wave-actuator iface))
               (ba  (DeviceSpanSessionIface-batched-actuator iface))
               (wr  (WaveActuatorIface-exec-coalesced-wave! wa '#s32() 0 '#s32(7 8 9) 3 #f))
               (br  (BatchedWaveActuatorIface-exec-batched-mcone-wave!
                      ba '#s32(0 1) '#() '#s32(0 0) '#() '#s32(0 0) '#u64(0 0) 2 '#u8(0 0))))
          (check (dec 42) => "tok-42")
          (check (vector-ref wr 0) => 2)
          (check (vector-ref wr 1) => 42)
          (check (vector-length (vector-ref br 0)) => 2)
          (check (unbox waves-b) => 2))))

    (test-case "Platform-agnostic device span telemetry sink and collector"
      (reset-device-span-actuator-telemetry!)
      (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 0 1)
      (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 1 2)
      (telemetry-sink-record-slot! default-device-span-actuator-telemetry-sink 2 10)
      (let ((snap (device-span-actuator-telemetry-snapshot))
            (ht   (device-span-actuator-telemetry-hash))
            (prom (telemetry-prometheus-lines DeviceSpanActuatorCollector.)))
        (check (cdr (assq 'sessions-opened snap)) => 1)
        (check (cdr (assq 'waves-executed snap)) => 2)
        (check (cdr (assq 'tokens-verified snap)) => 10)
        (check (cdr (assq 'tokens-per-wave-x100 snap)) => 500)
        (check (hash-ref ht "tokens_verified") => 10)
        (check (pair? prom) => #t)
        (for-each
          (lambda (ln) (check (%contains-vendor? ln) => #f))
          prom))
      (reset-device-span-actuator-telemetry!))

    (test-case "Unified exports across compute-plane graph bridge and causal-ir executor"
      (check (procedure? device-graph-span-session-iface) => #t)
      (check (procedure? device-graph-span-stratum-actuator) => #t)
      (check (procedure? device-exec-tree-wave!) => #t)
      (check (procedure? device-exec-single-wave-mcone!) => #t)
      (check (procedure? cir-lift-nl-prose-via-device!) => #t)
      (check (procedure? cir-run-device-residual-scorer!) => #t)
      (check (procedure? cir-render-proof-via-device!) => #t)
      (check (procedure? try-serve-causal-ir-request!) => #t)
      (check (procedure? try-serve-openai-span-direct!) => #t))))
