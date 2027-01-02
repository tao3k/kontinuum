;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative C4-Ordered Composable Rewriter Stack — Session Admission,
;;; Live 4D Attachment, Quiescent Deferred Upgrade, & Owned-GPU Teardown
;;; (`runtime/wavefront/composable-rewriter-stack.ss`).
;;;
;;; Core state, hook registries, canonical sync, & setters live in
;;; `composable-rewriter-stack-core.ss` (re-exported here with 100% parity).
;;; Strictly ZERO C/FFI, ZERO raw mutex, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-q4gpu-arena-min-batch
                 wave-gov-holographic-moe-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 lightweight-accel-floor-ram-mb
                 dense-pvm-live-profile)
        (only-in :tao3k/kontinuum/std/algorithms/weight-wiring-and-attention-cert-policy
                 certified-attention-upgrade-admissible?
                 entropy-sensor-attach-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swapout-pages-per-s
                 host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-scale-invariant-arena-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
                 q4gpu-arena-effective-min-batch)
        (only-in "device-program.ss" gpu-prog-has-recurrent? gpu-program-has-moe?)
        (only-in "pre-wired-expert-slab-driver.ss"
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?)
        (only-in "super-topm-topology.ss" super-topm-discover-global-layers)
        "graph-dispatch-encoder.ss"
        "superstage-fusion-rewriter.ss"
        "gpu-weight-arena.ss"
        "q4k-gpu-weight-arena.ss"
        "mimo-flash-rewriter.ss"
        "certified-super32-driver.ss"
        "holographic-router-tap.ss"
        "holographic-moe-corouter.ss"
        "logit-entropy-sensor.ss"
        "persistent-megakernel-rewriter.ss"
        "composable-rewriter-stack-core.ss")

(export
  (struct-out c4-rewriter-stack)
  create-c4-rewriter-stack
  c4-rewriter-stack-sync!
  c4-register-post-tap-hook!
  c4-register-pre-submit-hook!
  c4-rewriter-stack-set-superstage!
  c4-rewriter-stack-attach-superstage!
  c4-rewriter-stack-attach-live-four-dim!
  c4-q4gpu-session-admissible?
  c4-q4kgpu-session-admissible?
  rewriter-stack-upgrade-deferred-arena!
  c4-rewriter-stack-free-owned!
  c4-rewriter-stack-set-q4gpu!
  c4-rewriter-stack-set-q4kgpu!
  c4-rewriter-stack-set-pvm!
  c4-rewriter-stack-set-super32!
  c4-rewriter-stack-set-mimo-flash!
  c4-rewriter-stack-set-super-topm!
  c4-rewriter-stack-set-mimo-sparse-topm!
  c4-rewriter-stack-set-certified-super32!
  c4-rewriter-stack-set-holographic-tap!
  c4-rewriter-stack-set-holographic-moe-corouter!
  c4-rewriter-stack-set-logit-entropy-sensor!
  c4-rewriter-stack-q4gpu-arena
  c4-rewriter-stack-active-mimo-flash
  c4-rewriter-stack-active-mimo-sparse-topm
  c4-rewriter-stack-active-certified-super32
  c4-rewriter-stack-active-holographic-tap
  c4-rewriter-stack-active-holographic-moe-corouter
  c4-rewriter-stack-active-logit-entropy-sensor
  c4-rewriter-stack-requires-full-kv?
  c4-rewriter-stack-on-turn-reset!
  c4-rewriter-stack-sync-hologram-after-prefill!
  c4-rewriter-stack-active-layers
  c4-rewriter-stack-with-pvm-suspended
  C4RewriterStack. composable-rewriter-stack-fault-count reset-composable-rewriter-stack-fault-count!)

(def (%c4-log-skip (label : :string) e)
  (display label (host-console-error-port))
  (display-exception e (host-console-error-port))
  #f)

(def (%c4-session-arena-admissible? prog (tenc : graph-tape-encoder) enable-flag
                                    (est-b : :fixnum) (max-dense-b : :fixnum)) => :boolean
  (cond
    ((or (not prog) (eq? enable-flag #f) (<= est-b 0) (> est-b max-dense-b)) #f)
    (else
     (let* ((has-moe? (and (graph-tape-has-range-submit-hook? tenc) #t))
            (pdrv     (and has-moe? (pre-wired-expert-slab-driver-for-prog prog)))
            (inram?   (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
            (est-mb   (quotient (+ est-b 1048575) 1048576))
            (tel      (host-os-detailed-memory-telemetry))
            (tram     (host-memory-telemetry-total-ram-mib tel))
            (avail    (host-memory-telemetry-effective-avail-mib tel))
            (swp-pps  (host-memory-telemetry-swapout-pages-per-s tel))
            (prs      (host-memory-telemetry-kernel-pressure-level tel))
            (da-flr   (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum)))
       (wavefront-scale-invariant-arena-admissible?
         has-moe? inram? #f #t 0 tram avail est-mb da-flr prs swp-pps
         +q4gpu-moe-inram-max-pack-mib+)))))

(def (c4-q4gpu-session-admissible? prog (tenc : graph-tape-encoder) enable-q4gpu?) => :boolean
  (cond
    ((not prog) #f)
    ((and (not (graph-tape-has-range-submit-hook? tenc)) (not (eq? enable-q4gpu? 'auto)))
     (not (not enable-q4gpu?)))
    (else
     (%c4-session-arena-admissible?
       prog tenc enable-q4gpu? (q4gpu-arena-estimate-bytes prog) +q4gpu-auto-max-dense-bytes+))))

(def (c4-q4kgpu-session-admissible? prog (tenc : graph-tape-encoder) enable-q4kgpu?) => :boolean
  (if (not prog)
    #f
    (%c4-session-arena-admissible?
      prog tenc enable-q4kgpu? (q4kgpu-arena-estimate-bytes prog) +q4gpu-auto-max-dense-bytes+)))

(def (c4-rewriter-stack-attach-live-four-dim! (stack : c4-rewriter-stack) prog
                                              (tenc : graph-tape-encoder)
                                              (avail-ram-mb : :fixnum)
                                              (floor-ram-mb : :fixnum := 8192)
                                              allow-sync-arena-pack?: (allow-pack? : :boolean := #t)
                                              swap-used-mb: (swap-used-mb : :fixnum := 0)
                                              pressure-level: (pressure-level : :fixnum := 0)) => :list
  (when prog (gpu-prog-has-recurrent? prog))
  (let* ((ssf      (c4-rewriter-stack-attach-superstage! stack tenc))
         (g-layers (if prog (super-topm-discover-global-layers prog) '()))
         (mimo     (and prog (pair? g-layers)
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] mimo-flash attach skipped: " e))
                          (lambda ()
                            (let ((mb (mimo-flash-bank-discover! prog)))
                              (c4-rewriter-stack-set-mimo-flash! stack tenc mb)
                              mb)))))
         (has-rec? (and prog (gpu-prog-has-recurrent? prog)))
         (has-moe? (and prog (gpu-program-has-moe? prog)))
         (inram?   (and has-moe?
                        (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                          (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv)))))
         (q4-min-b (q4gpu-arena-effective-min-batch has-rec? has-moe?))
         (est-b    (if (and prog (or (not has-moe?) inram?)) (q4gpu-arena-estimate-bytes prog) 0))
         (est-mb   (quotient (+ est-b 1048575) 1048576))
         (tel-ar   (host-os-detailed-memory-telemetry))
         (tram-mb  (host-memory-telemetry-total-ram-mib tel-ar))
         (swp-pps  (host-memory-telemetry-swapout-pages-per-s tel-ar))
         (da-flr   (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum))
         (admit-q4 (and (<= est-b +q4gpu-auto-max-dense-bytes+)
                        (wavefront-scale-invariant-arena-admissible?
                          has-moe? inram? #f allow-pack? 0 tram-mb avail-ram-mb est-mb
                          (fxmin floor-ram-mb da-flr) pressure-level swp-pps
                          +q4gpu-moe-inram-max-pack-mib+)))
         (q4ar     (and admit-q4
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] q4gpu-arena attach skipped: " e))
                          (lambda ()
                            (let ((a (q4gpu-arena-create prog)))
                              (when (q4gpu-weight-arena? a)
                                (c4-rewriter-stack-set-q4gpu!
                                  stack tenc a mode: 'pareto-f32 min-b: q4-min-b max-b: 64))
                              a)))))
         (est-kb   (if (and prog (not (q4gpu-weight-arena? q4ar)) (or (not has-moe?) inram?))
                     (q4kgpu-arena-estimate-bytes prog) 0))
         (est-kmb  (quotient (+ est-kb 1048575) 1048576))
         (admit-q4k (and (fx> est-kmb 0)
                         (<= est-kb +q4gpu-auto-max-dense-bytes+)
                         (wavefront-scale-invariant-arena-admissible?
                           has-moe? inram? #f allow-pack? 0 tram-mb avail-ram-mb est-kmb
                           (fxmin floor-ram-mb da-flr) pressure-level swp-pps
                           +q4gpu-moe-inram-max-pack-mib+)))
         (q4kar    (and admit-q4k
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] q4kgpu-arena attach skipped: " e))
                          (lambda ()
                            (let ((a (q4kgpu-arena-create prog)))
                              (when (q4kgpu-weight-arena? a)
                                (c4-rewriter-stack-set-q4kgpu! stack tenc a min-b: 3 max-b: 64))
                              a)))))
         (les      (and prog
                        (entropy-sensor-attach-admissible?
                          #t (and (logit-entropy-sensor? (c4-rewriter-stack-logit-entropy-sens stack)) #t) 528)
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] logit-entropy-sensor attach skipped: " e))
                          (lambda ()
                            (let ((s (logit-entropy-sensor-discover! prog)))
                              (if (and (logit-entropy-sensor? s)
                                       (logit-entropy-sensor-supported? s)
                                       (entropy-sensor-attach-admissible?
                                         #t #f (logit-entropy-sensor-observer-bytes s)))
                                (begin (c4-rewriter-stack-set-logit-entropy-sensor! stack tenc s) s)
                                (begin (when (logit-entropy-sensor? s) (logit-entropy-sensor-free! s)) #f)))))))
         (pvm      (and (q4gpu-weight-arena? q4ar)
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] persistent-megakernel attach skipped: " e))
                          (lambda ()
                            (let* ((prof (dense-pvm-live-profile #t has-moe?))
                                   (b    (and (not (eq? prof 'disabled))
                                              (persistent-megakernel-bank-create!
                                                prog profile: prof q4gpu-arena: q4ar))))
                              (when (persistent-megakernel-bank? b)
                                (c4-rewriter-stack-set-pvm! stack tenc b))
                              b))))))
    `((superstage-fusion     . ,(and (superstage-fusion-bank? ssf) #t))
      (mimo-flash            . ,(and (mimo-flash-bank? mimo) #t))
      (logit-entropy-sensor  . ,(and (logit-entropy-sensor? les) #t))
      (q4gpu-arena           . ,(and (q4gpu-weight-arena? q4ar) #t))
      (q4kgpu-arena          . ,(and (q4kgpu-weight-arena? q4kar) #t))
      (persistent-megakernel . ,(and (persistent-megakernel-bank? pvm) #t))
      (est-pack-mb           . ,(if (fx> est-mb 0) est-mb est-kmb))
      (active-layers         . ,(c4-rewriter-stack-active-layers stack)))))

(def (rewriter-stack-upgrade-deferred-arena!
       (stack : c4-rewriter-stack) prog (tenc : graph-tape-encoder)
       (active-turns : :fixnum) (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum := 8192)
       allow-sync-pack?: (allow-pack? : :boolean := #t)
       swap-used-mb: (swap-used-mb : :fixnum := 0)
       pressure-level: (pressure-level : :fixnum := 0)
       skip-certified-super32?: (skip-cs32? : :boolean := #f)) => :boolean
  (when prog (gpu-prog-has-recurrent? prog))
  (using (st stack :- c4-rewriter-stack)
    (let* ((has-rec? (and prog (gpu-prog-has-recurrent? prog)))
           (has-moe? (and prog (gpu-program-has-moe? prog)))
           (inram?   (and has-moe?
                          (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
                            (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv)))))
           (q4-min-b (q4gpu-arena-effective-min-batch has-rec? has-moe?))
           (has-q4?  (and (vector? st.q4gpu-entry) #t))
           (est-b    (if (and prog (or (not has-moe?) inram?) (not has-q4?))
                       (q4gpu-arena-estimate-bytes prog) 0))
           (est-mb   (quotient (+ est-b 1048575) 1048576))
           (tel-ar   (host-os-detailed-memory-telemetry))
           (tram-mb  (host-memory-telemetry-total-ram-mib tel-ar))
           (swp-pps  (host-memory-telemetry-swapout-pages-per-s tel-ar))
           (da-flr   (:- (.@ WaveExecutionGovernorSpec. dense-arena-headroom-floor-mib) :fixnum))
           (admit-q4 (and (<= est-b +q4gpu-auto-max-dense-bytes+)
                          (wavefront-scale-invariant-arena-admissible?
                            has-moe? inram? has-q4? allow-pack? active-turns tram-mb avail-ram-mb est-mb
                            (fxmin floor-ram-mb da-flr) pressure-level swp-pps
                            +q4gpu-moe-inram-max-pack-mib+)))
           (q4-ok?   (if (not admit-q4) #f
                       (let* ((q4ar (with-catch
                                      (lambda (e) (%c4-log-skip "[c4-stack] deferred q4gpu-arena upgrade skipped: " e))
                                      (lambda ()
                                        (let ((a (q4gpu-arena-create prog)))
                                          (when (q4gpu-weight-arena? a)
                                            (c4-rewriter-stack-set-q4gpu!
                                              stack tenc a mode: 'pareto-f32 min-b: q4-min-b max-b: 64))
                                          a))))
                              (_pvm (and (q4gpu-weight-arena? q4ar)
                                         (with-catch
                                           (lambda (e) (%c4-log-skip "[c4-stack] deferred persistent-megakernel upgrade skipped: " e))
                                           (lambda ()
                                             (let* ((prof (dense-pvm-live-profile #t has-moe?))
                                                    (b    (and (not (eq? prof 'disabled))
                                                               (persistent-megakernel-bank-create!
                                                                 prog profile: prof q4gpu-arena: q4ar))))
                                               (when (persistent-megakernel-bank? b)
                                                 (c4-rewriter-stack-set-pvm! stack tenc b))
                                               b))))))
                         (and (q4gpu-weight-arena? q4ar) #t))))
           (has-q4k? (and (vector? st.q4kgpu-entry) #t))
           (est-kb   (if (and prog (not has-q4?) (not q4-ok?) (not has-q4k?) (or (not has-moe?) inram?))
                       (q4kgpu-arena-estimate-bytes prog) 0))
           (est-kmb  (quotient (+ est-kb 1048575) 1048576))
           (admit-q4k (and (fx> est-kmb 0)
                           (<= est-kb +q4gpu-auto-max-dense-bytes+)
                           (wavefront-scale-invariant-arena-admissible?
                             has-moe? inram? has-q4k? allow-pack? active-turns tram-mb avail-ram-mb est-kmb
                             (fxmin floor-ram-mb da-flr) pressure-level swp-pps
                             +q4gpu-moe-inram-max-pack-mib+)))
           (q4k-ok?  (if (not admit-q4k) #f
                       (let ((a (with-catch
                                  (lambda (e) (%c4-log-skip "[c4-stack] deferred q4kgpu-arena upgrade skipped: " e))
                                  (lambda ()
                                    (let ((ar (q4kgpu-arena-create prog)))
                                      (when (q4kgpu-weight-arena? ar)
                                        (c4-rewriter-stack-set-q4kgpu! stack tenc ar min-b: 3 max-b: 64))
                                      ar)))))
                         (and (q4kgpu-weight-arena? a) #t))))
           (lw-floor (lightweight-accel-floor-ram-mb floor-ram-mb))
           (g-cnt    (if prog (length (super-topm-discover-global-layers prog)) 0))
           (est-env  (if (fx> g-cnt 0) (fx* g-cnt 4) 0))
           (admit-cs (and prog (not skip-cs32?)
                          (certified-attention-upgrade-admissible?
                            g-cnt (and (certified-super32-bank? st.certified-super32) #t)
                            active-turns #t avail-ram-mb est-env lw-floor)))
           (cs-ok?   (if (not admit-cs) #f
                       (with-catch
                         (lambda (e) (%c4-log-skip "[c4-stack] deferred certified-super32 upgrade skipped: " e))
                         (lambda ()
                           (let ((cb (certified-super32-bank-discover! prog certificate: ZeroUlpExactCert.)))
                             (if (and (certified-super32-bank? cb)
                                      (fx> (vector-length (certified-super32-bank-layers cb)) 0))
                               (begin (c4-rewriter-stack-set-certified-super32! stack tenc cb) #t)
                               (begin (when (certified-super32-bank? cb) (certified-super32-bank-free! cb)) #f)))))))
           (has-holo? (and (holographic-router-tap? st.holographic-tap)
                           (holographic-moe-corouter? st.holographic-moe-cr)))
           (pw-moe?   (graph-tape-has-range-submit-hook? tenc))
           (admit-hm  (and prog
                           (wave-gov-holographic-moe-admissible?
                             has-moe? pw-moe? has-holo? active-turns avail-ram-mb lw-floor 8192)))
           (hm-ok?    (if (not admit-hm) #f
                        (with-catch
                          (lambda (e) (%c4-log-skip "[c4-stack] deferred holographic-moe attach skipped: " e))
                          (lambda ()
                            (let* ((tap (holographic-router-tap-discover! prog))
                                   (cr  (holographic-moe-corouter-discover!
                                          prog certificate: ZeroUlpExactCert.
                                          spine-rows: 1 slc-ring-enabled?: #t))
                                   (tot (fx+ (if (holographic-router-tap? tap) (holographic-router-tap-tap-buf-bytes tap) 0)
                                             (if (holographic-moe-corouter? cr) (holographic-moe-corouter-mask-buf-bytes cr) 0))))
                              (if (and (holographic-router-tap? tap) (holographic-router-tap-supported? tap)
                                       (holographic-moe-corouter? cr) (holographic-moe-corouter-supported? cr)
                                       (wave-gov-holographic-moe-admissible?
                                         has-moe? pw-moe? has-holo? active-turns avail-ram-mb lw-floor tot))
                                (begin
                                  (set! st.holographic-tap tap)
                                  (set! st.holographic-moe-cr cr)
                                  (c4-rewriter-stack-sync! stack tenc)
                                  #t)
                                (begin
                                  (when (holographic-router-tap? tap) (holographic-router-tap-free! tap))
                                  (when (holographic-moe-corouter? cr) (holographic-moe-corouter-free! cr))
                                  #f))))))))
      (or q4-ok? q4k-ok? cs-ok? hm-ok?))))

(def (c4-rewriter-stack-free-owned! (stack : c4-rewriter-stack) (tenc-opt #f)) => :void
  (using (st stack :- c4-rewriter-stack)
    (let ((pvm  st.pvm-bank)
          (mimo st.mimo-flash-bank)
          (cs32 st.certified-super32)
          (les  st.logit-entropy-sens)
          (htap st.holographic-tap)
          (hcr  st.holographic-moe-cr)
          (q4   (and (vector? st.q4gpu-entry) (vector-ref (:- st.q4gpu-entry :vector) 0)))
          (q4k  (and (vector? st.q4kgpu-entry) (vector-ref (:- st.q4kgpu-entry :vector) 0))))
      (set! st.superstage-bank #f)
      (set! st.q4gpu-entry #f)
      (set! st.q4kgpu-entry #f)
      (set! st.pvm-bank #f)
      (set! st.mimo-flash-bank #f)
      (set! st.certified-super32 #f)
      (set! st.logit-entropy-sens #f)
      (set! st.holographic-tap #f)
      (set! st.holographic-moe-cr #f)
      (when (graph-tape-encoder? tenc-opt)
        (c4-rewriter-stack-sync! stack (:- tenc-opt graph-tape-encoder)))
      (when (holographic-router-tap? htap)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (holographic-router-tap-free! (:- htap holographic-router-tap)))))
      (when (holographic-moe-corouter? hcr)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (holographic-moe-corouter-free! (:- hcr holographic-moe-corouter)))))
      (when (certified-super32-bank? cs32)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (certified-super32-bank-free! (:- cs32 certified-super32-bank)))))
      (when (logit-entropy-sensor? les)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (logit-entropy-sensor-free! (:- les logit-entropy-sensor)))))
      (when (persistent-megakernel-bank? pvm)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (persistent-megakernel-bank-free! (:- pvm persistent-megakernel-bank)))))
      (when (mimo-flash-bank? mimo)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (mimo-flash-bank-free! (:- mimo mimo-flash-bank)))))
      (when (q4gpu-weight-arena? q4)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (q4gpu-arena-free! (:- q4 q4gpu-weight-arena)))))
      (when (q4kgpu-weight-arena? q4k)
        (with-catch %composable-rewriter-stack-record-fault! (lambda () (q4kgpu-arena-free! (:- q4k q4kgpu-weight-arena)))))))
  (void))

(.def (C4RewriterStack. self [AlgorithmEngineBase.])
  feature-name:        'declarative-c4-rewriter-stack
  implementation-name: 'canonical-super32-pvm-q4gpu-c4-stack
  zero-ulp-exact?:     #t
  create:              create-c4-rewriter-stack
  sync!:               c4-rewriter-stack-sync!
  requires-full-kv?:   c4-rewriter-stack-requires-full-kv?
  on-turn-reset!:      c4-rewriter-stack-on-turn-reset!
  sync-hologram!:      c4-rewriter-stack-sync-hologram-after-prefill!
  active-layers:       c4-rewriter-stack-active-layers)
