;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & PBT Suite: Zero-Interference Live Daemon `Tier-1` Admission
;;; (`CHF-2`), `Bucket-3` Cadence Telemetry Health (`CHF-3`), `--dry-run-boot`
;;; `BFL-4` Preflight Validation, and `Std.Telemetry` Prometheus Export.

(import :std/test
        :tao3k/kontinuum/std/telemetry/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export live-daemon-tier1-cadence-and-dryrun-test)

(def (%has-substr? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (fx<= nl 0) (fx< hl nl))
      #f
      (let lp ((i 0))
        (if (fx> (fx+ i nl) hl)
          #f
          (if (string=? (substring hay i (fx+ i nl)) needle)
            #t
            (lp (fx+ i 1))))))))

(def live-daemon-tier1-cadence-and-dryrun-test
  (test-suite "CHF-2/3 Live Daemon Tier-1 Admission, Cadence Telemetry & Dry-Run Preflight"
    (test-case "CHF-2 daemon-tier1-verify-admission strictly prevents foreground interference"
      ;; Shutdown always defers (0)
      (check (qsm.daemon-tier1-verify-admission #t #t 0 0 0 0) => 0)
      ;; Active requests > max-bg -> Tier-0 only (1)
      (check (qsm.daemon-tier1-verify-admission #f #t 0 1 0 0) => 1)
      ;; Inflight GPU slots > 0 -> Tier-0 only (1)
      (check (qsm.daemon-tier1-verify-admission #f #t 0 0 0 1) => 1)
      ;; Kernel VM pressure > 0 -> Tier-0 only (1)
      (check (qsm.daemon-tier1-verify-admission #f #t 1 0 0 0) => 1)
      ;; Probe disabled -> Tier-0 only (1)
      (check (qsm.daemon-tier1-verify-admission #f #f 0 0 0 0) => 1)
      ;; Quiescent & healthy -> admits online Tier-1 probe (2)
      (check (qsm.daemon-tier1-verify-admission #f #t 0 0 0 0) => 2))

    (test-case "CHF-2 make-daemon-guarded-tier1-margin-fn gates GPU probes and triggers CHF-1 trim"
      (let* ((sd? #f) (vmp 0) (act 0) (inf 0)
             (probe-calls 0) (ev-calls 0)
             (gov (qsm.create-cold-expert-trim-governor
                    #f trim-cadence: 1 rss-soft-cap-mib: 4096
                    expert-spans: (list (vector "/tmp/m.gguf" 4096 (* 32 1024 1024)))
                    rss-mib-fn: (lambda () 1800)
                    vm-pressure-fn: (lambda () 0)
                    evict-range-fn: (lambda (_p _o _n) (set! ev-calls (fx+ ev-calls 1)) 0)))
             (fn (l0gw.make-daemon-guarded-tier1-margin-fn
                   tier1-probe-fn: (lambda (_p _l) (set! probe-calls (fx+ probe-calls 1)) 4200)
                   shutting-down-fn: (lambda () sd?)
                   vm-pressure-fn:   (lambda () vmp)
                   active-reqs-fn:   (lambda () act)
                   inflight-gpu-fn:  (lambda () inf)
                   max-bg-active:    0)))
        (unwind-protect
          (begin
            (l0gw.attach-live-cold-expert-trim-governor! gov)
            ;; Foreground busy: must NOT call Tier-1 probe
            (set! act 2)
            (check (fn "Q" "A") => 0)
            (check probe-calls => 0)
            ;; Inflight GPU busy: must NOT call Tier-1 probe
            (set! act 0) (set! inf 1)
            (check (fn "Q" "A") => 0)
            (check probe-calls => 0)
            ;; VM pressure > 0: must NOT call Tier-1 probe
            (set! inf 0) (set! vmp 1)
            (check (fn "Q" "A") => 0)
            (check probe-calls => 0)
            ;; Quiescent & healthy: calls Tier-1 probe AND fires CHF-1 cold-expert trim!
            (set! vmp 0)
            (check (fn "Q" "A") => 4200)
            (check probe-calls => 1)
            (check ev-calls => 1)
            ;; Shutting down: must NOT call Tier-1 probe
            (set! sd? #t)
            (check (fn "Q" "A") => 0)
            (check probe-calls => 1))
          (l0gw.attach-live-cold-expert-trim-governor! #f))))

    (test-case "BFL-4 validate-live-federation-dry-run-boot! fails closed on invalid env"
      (let ((err-buf (open-output-string)))
        ;; Unset SHM -> admitted disabled (#t)
        (check (l0gw.validate-live-federation-dry-run-boot!
                 env-lookup: (lambda (_k) #f) err-port: err-buf) => #t)
        ;; Valid SHM & cadence -> admitted enabled (#t)
        (check (l0gw.validate-live-federation-dry-run-boot!
                 env-lookup: (lambda (k)
                               (cond ((string=? k "KONTINUUM_FEDERATION_SHM") "/tmp/kont-dryrun.shm")
                                     ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "8")
                                     ((string=? k "KONTINUUM_BUCKET3_TAIL_LIMIT") "16")
                                     (else #f)))
                 err-port: err-buf) => #t)
        ;; Invalid cut_interval == tail_limit -> rejected fail-closed (#f)
        (check (l0gw.validate-live-federation-dry-run-boot!
                 env-lookup: (lambda (k)
                               (cond ((string=? k "KONTINUUM_FEDERATION_SHM") "/tmp/kont-dryrun.shm")
                                     ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "16")
                                     ((string=? k "KONTINUUM_BUCKET3_TAIL_LIMIT") "16")
                                     (else #f)))
                 err-port: err-buf) => #f)
        (check (%has-substr? (get-output-string err-buf) "Fail-closed BFL-4") => #t)))

    (test-case "Live boot auto-attaches Bucket-3 cadence & exports CHF-1/CHF-3 in /metrics & Prometheus"
      (let ((shm (string-append "/tmp/kont-live-daemon-chf-test-" (number->string (random-integer 1000000)) ".shm"))
            (gw  (l0gw.create-l0-morphism-gateway)))
        (unwind-protect
          (let ((peer (l0gw.boot-and-attach-live-federation-peer!
                        env-lookup: (lambda (k)
                                      (cond ((string=? k "KONTINUUM_FEDERATION_SHM") shm)
                                            ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "8")
                                            ((string=? k "KONTINUUM_BUCKET3_TAIL_LIMIT") "16")
                                            (else #f)))
                        vocab-digest: 248320
                        gateway: gw))
                (gov (qsm.create-cold-expert-trim-governor
                       #f trim-cadence: 1 rss-soft-cap-mib: 4096
                       expert-spans: (list (vector "/tmp/m.gguf" 4096 (* 16 1024 1024)))
                       rss-mib-fn: (lambda () 1500)
                       vm-pressure-fn: (lambda () 0)
                       evict-range-fn: (lambda (_p _o _n) 0))))
            (check (efed.epistemic-federation-peer? peer) => #t)
            (check (efed.epistemic-bucket3-cadence-controller? (l0gw.active-live-bucket3-cadence-controller)) => #t)
            (l0gw.attach-live-cold-expert-trim-governor! gov)
            (qsm.cold-expert-trim-governor-after-harvest! gov verifies-added: 1 active-decode-wave?: #f)
            ;; Record 8 tokens -> cadence requests emit -> mark cut emitted -> healthy (#t)
            (let ((b3c (l0gw.active-live-bucket3-cadence-controller)))
              (do ((i 0 (fx+ i 1))) ((fx>= i 7))
                (check (efed.bucket3-cadence-record-token! b3c 64) => 'continue-decode))
              (check (efed.bucket3-cadence-record-token! b3c 64) => 'emit-cutset)
              (check (efed.bucket3-cadence-mark-cut-emitted! b3c) => 1)
              (check (l0gw.l0-morphism-gateway-bucket3-cadence-healthy?) => #t)
              (let ((mh (l0gw.l0-morphism-gateway-metrics-hash gw)))
                (check (hash-get mh "peer_attached") => #t)
                (check (hash-get mh "bucket3_cadence_healthy") => #t)
                (check (hash-table? (hash-get mh "bucket3_cadence")) => #t)
                (check (hash-get (hash-get mh "bucket3_cadence") "cuts-emitted") => 1)
                (check (hash-table? (hash-get mh "cold_expert_trim")) => #t)
                (check (hash-get (hash-get mh "cold_expert_trim") "trims-executed") => 1))
              (let ((plines (telemetry-prometheus-lines l0gw.L0MorphismGatewayTelemetryCollector.)))
                (check (fx= (length plines) 39) => #t)
                (check (pair? (filter (lambda (ln) (%has-substr? ln "cold_expert_trims")) plines)) => #t)
                (check (pair? (filter (lambda (ln) (%has-substr? ln "bucket3_cuts_emitted")) plines)) => #t))
              ;; Breaching cut-interval without flushing flips CHF-3 health to #f!
              (do ((i 0 (fx+ i 1))) ((fx>= i 9))
                (efed.bucket3-cadence-record-token! b3c 64))
              (check (l0gw.l0-morphism-gateway-bucket3-cadence-healthy?) => #f)))
          (begin
            (l0gw.detach-and-close-live-federation-peer! gw)
            (check (l0gw.active-live-bucket3-cadence-controller) => #f)
            (check (l0gw.active-live-cold-expert-trim-governor) => #f)
            (with-catch (lambda (_e) (void)) (lambda () (delete-file shm)))))))))
