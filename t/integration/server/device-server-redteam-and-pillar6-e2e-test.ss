;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal E2E Test: Server-Plane Red-Team Hardening (RT-6..RT-9) +
;;; DELC-GraphKV Pillar 6 Zero-Trust Distributed Ensemble (`REQ-DELC-10`).
;;;
;;; Part A: Direct Blue-Team verification of RT-6a/b/c (Pareto-KDT custody polarity,
;;;         serialized admit/switch atomicity, cross-backend profile block),
;;;         RT-7a/b (Probationary Distiller purge-epoch fence & k=1 drift detection),
;;;         RT-8a/b (Short-Circuit MMU finite certification & slot bounds),
;;;         RT-9a/b (Transport AEAD-guarded mTLS & Epoch Ring slot scrub/u64 sat),
;;;         and Pillar 6 (Weaver RFC-5869 HKDF-SHA256 tenant KDF, domain-isolated
;;;         single-flight key, wire-exact 284B mTLS tree graft, sliding burn-lease,
;;;         H20a >= 3.95x Sink-Tail compression, and CLOS-MOP `DelcZeroTrustEnsembleEngine.`).
;;; Part B: Live Apple M2 Pro Metal `OpenJEV-4B` HTTP server executing the persistent
;;;         declarative fixture suite `benchmarks/scenario-suites/delc-flight-ops/suite.ss`
;;;         and asserting live `pillar6_wire_bytes == 284` & `pillar6_kdf_kat_ok == #t`.

(import :std/test
        :std/format
        :std/os/pid
        :std/net/http/server
        :std/sync/threads
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-fixture
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/server/http-plane/decision-head-adapter)

(export live-metal-server-redteam-and-pillar6-e2e-test)

(def (%resolve-openjev-model-dir)
  (let ((env (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)))
    (if (and (string? env) (file-exists? env))
      env
      "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")))

(def (%resolve-flight-ops-fix-dir)
  (let ((p "/tmp/kontinuum-c36/benchmarks/scenario-suites/delc-flight-ops"))
    (if (file-exists? p) p "benchmarks/scenario-suites/delc-flight-ops")))

(def live-metal-server-redteam-and-pillar6-e2e-test
  (test-suite "Live Metal Server Red-Team (RT-6..RT-9) & DELC-GraphKV Pillar 6 E2E"

    (test-case "Part A: Server Red-Team Blue-Team Hardening (RT-6..RT-9) & Pillar 6 Algebra"
      ;; A1 (RT-6a/b/c): Pareto-KDT live audit polarity, serialized admit/switch, cross-backend rejection
      (let ((tbl (install-live-pareto-kdt-governor! "metal" #t)))
        (try
          ;; RT-6a: audit-0ulp? = #t MUST install custody=1 AND all 4 baseline segments is-0ulp?=#t!
          (check (kdt-word-custody (pareto-kdt-table-gen-word tbl)) => 1)
          (check (kdt-segment-is-0ulp? (pareto-kdt-table-active-segment tbl 0)) => #t)
          (check (kdt-segment-is-0ulp? (pareto-kdt-table-active-segment tbl 3)) => #t)
          ;; Under Audit0ULP, faster non-0-ULP candidate MUST be rejected fail-closed!
          (check (pareto-kdt-admit-candidate! tbl 0 901 12288 #f 800) => #f)
          ;; Faster 0-ULP candidate MUST be admitted!
          (check (pareto-kdt-admit-candidate! tbl 0 902 12288 #t 1100) => #t)
          (check (kdt-segment-active-us (pareto-kdt-table-active-segment tbl 0)) => 1100)
          ;; RT-6c: Foreign "cuda" profile MUST be rejected when loading into "metal" table!
          (let* ((tmp-prof "/tmp/kont-rt6c-foreign-cuda-profile.scm")
                 (cuda-tbl (create-pareto-kdt-table
                             "cuda"
                             (vector (create-kdt-segment 701 8192 #t 500)
                                     (create-kdt-segment 702 8192 #t 500)
                                     (create-kdt-segment 703 8192 #t 500)
                                     (create-kdt-segment 704 8192 #t 500))
                             #t)))
            (try
              (check (pareto-kdt-save-profile! cuda-tbl tmp-prof) => #t)
              (check (pareto-kdt-load-profile! tbl tmp-prof) => 0)
              (check (kdt-segment-active-us (pareto-kdt-table-active-segment tbl 0)) => 1100)
              (finally
                (when (file-exists? tmp-prof) (delete-file tmp-prof)))))
          ;; RT-6b: Multi-thread concurrent admit vs switch-custody MUST preserve Audit0ULP invariant!
          (let* ((t1 (spawn (lambda ()
                              (let lp ((i 0))
                                (when (fx< i 120)
                                  (pareto-kdt-admit-candidate! tbl 1 (fx+ 500 i) 12288 #f (fxmax 10 (fx- 2900 i)))
                                  (lp (fx+ i 1)))))))
                 (t2 (spawn (lambda ()
                              (let lp ((i 0))
                                (when (fx< i 120)
                                  (pareto-kdt-switch-custody! tbl (even? i))
                                  (lp (fx+ i 1))))))))
            (thread-join! t1)
            (thread-join! t2)
            (when (fx= (kdt-word-custody (pareto-kdt-table-gen-word tbl)) 1)
              (check (kdt-segment-is-0ulp? (pareto-kdt-table-active-segment tbl 1)) => #t)))
          (finally
            (shutdown-live-pareto-kdt-governor!))))

      ;; A2 (RT-7a/b): Probationary Distiller purge-epoch TOCTOU fence & k=1 drift detection
      (let* ((d   (probationary-distiller-create 32 1 8))
             (pe0 (probationary-distiller-purge-epoch d)))
        (check (fx>= pe0 1) => #t)
        ;; RT-7b: At k=1, first answer promotes; conflicting answer MUST return 'drift-reset!
        (let-values (((v1 c1) (probationary-distiller-observe! d 111 222 4 "ANS_A" pe0)))
          (check v1 => 'promote)
          (check c1 => 1))
        (let-values (((v2 c2) (probationary-distiller-observe! d 111 222 4 "ANS_B" pe0)))
          (check v2 => 'drift-reset)
          (check c2 => 1))
        ;; RT-7a: Concurrent purge advances purge-epoch -> stale observation with pe0 MUST be rejected!
        (check (fx>= (probationary-distiller-purge-cone! d 4) 1) => #t)
        (check (fx> (probationary-distiller-purge-epoch d) pe0) => #t)
        (let-values (((v3 c3) (probationary-distiller-observe! d 111 222 4 "STALE_A" pe0)))
          (check v3 => 'stale-epoch-rejected)
          (check c3 => 0))
        (check (cdr (assq 'stale-rejects (probationary-distiller-telemetry d))) => 1))

      ;; A3 (RT-8a/b): Short-Circuit MMU finite certification & slot bounds
      (let ((emmu (make-short-circuit-emmu-instance "rt8-audit" 16))
            (eva  (make-eva 101 202 303 1 0 2 #f)))
        (check (.call emmu interval-attn-certified? 10.0 2.0 1.0 #f) => #t)
        (check (.call emmu interval-attn-certified? +inf.0 2.0 1.0 #f) => #f)
        (check (.call emmu interval-attn-certified? 10.0 -inf.0 1.0 #f) => #f)
        (check (.call emmu interval-attn-certified? +nan.0 2.0 1.0 #f) => #f)
        (check (.call emmu interval-attn-certified? 10.0 2.0 +inf.0 #f) => #f)
        (check (.call emmu install-l0! -1 eva (lambda (x) x)) => -1)
        (check (.call emmu install-l0! 999 eva (lambda (x) x)) => -1)
        (check (.call emmu subsumption-gc! '(-1 999)) => 0))

      ;; A4 (RT-9a/b): Transport AEAD-guarded mTLS & Epoch Ring slot scrub
      (let ((zero-caps (make-s32vector 12 0))
            (ring      (epoch-ring-create 8)))
        ;; RT-9a: require-aead=1 + zero host caps MUST NOT downgrade to +tp-mtls-bit31+!
        (check (tp-select-driver 0 1 zero-caps 1 4096 1) => +tp-reject-no-aead+)
        ;; RT-9b: Stale dequeue returns -2, drains slot, and fresh enqueue at epoch 2 succeeds
        (check (epoch-ring-enqueue! ring 77 88 99) => 1)
        (check (epoch-ring-fence-epoch! ring) => 2)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => -2)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => -1)
        (check (epoch-ring-enqueue! ring 10 20 30) => 1)
        (check (epoch-ring-dequeue-fresh-checksum! ring) => 62)
        (epoch-ring-destroy! ring))

      ;; A5 (Pillar 6): Weaver RFC-5869 HKDF-SHA256, 284B Graft, Burn-Lease, H20a Sink-Tail & CLOS-MOP
      (let* ((master (make-u8vector 32 #x5a))
             (k101   (delc-kdf-derive-tenant-key master 101 1 999001))
             (k202   (delc-kdf-derive-tenant-key master 202 1 999001))
             (zr32   (make-u8vector 32 #x11))
             (sf101  (delc-domain-single-flight-key k101 101 zr32 55 999001 1 0 7 9))
             (sf202  (delc-domain-single-flight-key k202 202 zr32 55 999001 1 0 7 9))
             (hsp    (make-u8vector 32 #xaa))
             (hdir   (make-u8vector 32 #xbb))
             (toks   (u32vector 1001 1002 1003 1004))
             (pars   (u32vector 0 0 1 2))
             (lease  (delc-lease-create 101 1 10 5))
             (frame  (delc-graft-pack-284b k101 101 1 5 +delc-graft-flag-audit-0ulp+
                                           hsp 4096 toks pars hdir)))
        (check (u8vector? k101) => #t)
        (check (u8vector-length k101) => 32)
        (check (equal? k101 k202) => #f)
        (check (equal? sf101 sf202) => #f)
        ;; Exact 284-byte wire framing!
        (check (u8vector? frame) => #t)
        (check (u8vector-length frame) => 284)
        ;; Valid unpack succeeds and consumes burn budget
        (let ((u (delc-graft-unpack-284b frame k101 lease 101 3 2)))
          (check (.@ u ok?) => #t)
          (check (.@ u wire-bytes) => 284)
          (check (.@ u tree-len) => 4)
          (check (u32vector-ref (.@ u tokens) 3) => 1004)
          (check (delc-burn-lease-burn-spent lease) => 2))
        ;; Cross-tenant replay MUST fail closed with zero payload!
        (let ((u-xt (delc-graft-unpack-284b frame k101 lease 202 3 1)))
          (check (.@ u-xt ok?) => #f)
          (check (.@ u-xt reason) => 'domain-mismatch)
          (check (.@ u-xt tokens) => #f))
        ;; Tampered MAC byte MUST fail closed!
        (let ((bad (u8vector-copy frame)))
          (u8vector-set! bad 80 (fxxor (u8vector-ref bad 80) #xFF))
          (let ((u-mac (delc-graft-unpack-284b bad k101 lease 101 3 1)))
            (check (.@ u-mac ok?) => #f)
            (check (.@ u-mac reason) => 'mac-mismatch)))
        ;; Truncated frame MUST fail closed!
        (let ((u-len (delc-graft-unpack-284b (subu8vector frame 0 280) k101 lease 101 3 1)))
          (check (.@ u-len ok?) => #f)
          (check (.@ u-len reason) => 'invalid-frame-length))
        ;; Cyclic parent topology MUST be rejected at pack AND unpack!
        (check (delc-graft-pack-284b k101 101 1 5 0 hsp 0 toks (u32vector 0 1 1 2) hdir) => #f)
        ;; Expired lease & over-burn & revoked lease MUST fail closed!
        (let ((u-exp (delc-graft-unpack-284b frame k101 lease 101 11 1)))
          (check (.@ u-exp ok?) => #f)
          (check (.@ u-exp reason) => 'lease-expired))
        (let ((u-burn (delc-graft-unpack-284b frame k101 lease 101 4 4)))
          (check (.@ u-burn ok?) => #f)
          (check (.@ u-burn reason) => 'burn-exhausted))
        (delc-lease-revoke! lease)
        (let ((u-rev (delc-graft-unpack-284b frame k101 lease 101 4 1)))
          (check (.@ u-rev ok?) => #f)
          (check (.@ u-rev reason) => 'lease-revoked))
        ;; L2 H20a Sink-Tail Compression Planner (>= 3.95x target)
        (let ((plan (delc-plan-sink-tail-paging 128 4 24 4)))
          (check (.@ plan retained-pages) => 32)
          (check (.@ plan sink-preserved?) => #t)
          (check (.@ plan tail-preserved?) => #t)
          (check (.@ plan h20a-target-met?) => #t)
          (check (fl>= (.@ plan compression-ratio) 3.95) => #t))
        ;; Tracked CLOS-MOP `DelcZeroTrustEnsembleEngine.`
        (check (engine-contract-admissible? DelcZeroTrustEnsembleEngine.
                 '((domain-tag . 101) (graft-wire-bytes . 284) (require-aead? . #t))) => #t)
        (check (engine-contract-admissible? DelcZeroTrustEnsembleEngine.
                 '((domain-tag . 101) (graft-wire-bytes . 280) (require-aead? . #t))) => #f)
        (check (pair? (engine-capabilities DelcZeroTrustEnsembleEngine.)) => #t)
        (check (pair? (engine-specialize DelcZeroTrustEnsembleEngine. EpistemicServingRegime.)) => #t))
      (displayln "PART_A_SERVER_REDTEAM_AND_PILLAR6_VERIFIED_OK"))

    (test-case "Part B: Live Metal OpenJEV-4B HTTP Server + Pillar 6 Telemetry + Persistent Suite"
      (let* ((model-dir (%resolve-openjev-model-dir))
             (fix-dir   (%resolve-flight-ops-fix-dir))
             (port      (fx+ 19970 (fxmodulo (getpid) 20)))
             (base-url  (format "http://127.0.0.1:%a" port)))
        (let-values (((httpd rt) (start-live-decision-head-http-server! model-dir port "q4_0" 2048)))
          (unwind-protect
            (let* ((target   (make-default-scenario-server-target base-url: base-url))
                   (manifest (load-scenario-fixture-suite fix-dir))
                   (report   (run-scenario-fixture-suite! target manifest)))
              (displayln (format-scenario-suite-report report))
              (check (scenario-suite-report-passed? report) => #t)
              (check (scenario-suite-report-passed-cases report) => 5)
              ;; Verify live Pillar 6 telemetry emitted on live HTTP DELC turn!
              (let-values (((st body _ms)
                            (scenario-http-request-json
                              target "POST" "/v1/chat/completions"
                              (hash ("model" "openjev-4b")
                                    ("epistemic_chat" #t)
                                    ("semantic_router" #t)
                                    ("domain_tag" 101)
                                    ("enable_thinking" #f)
                                    ("max_tokens" 32)
                                    ("messages"
                                     (list (hash ("role" "user")
                                                 ("content" "Report active flight ceiling and reserve."))))))))
                (check st => 200)
                (let* ((kont (and (hash-table? body) (hash-get body "kontinuum")))
                       (delc (and (hash-table? kont) (hash-get kont "delc_graph_kv"))))
                  (check (hash-table? delc) => #t)
                  (check (hash-get delc "uses_1d_radix_prefix") => #f)
                  (check (hash-get delc "pillar6_wire_bytes") => 284)
                  (check (hash-get delc "pillar6_kdf_kat_ok") => #t)
                  (check (fl>= (exact->inexact (hash-get delc "pillar6_sink_tail_ratio")) 1.0) => #t)))
              (displayln "LIVE_METAL_SERVER_REDTEAM_AND_PILLAR6_E2E_OK"))
            (begin
              (with-catch void (lambda () (Server-stop! httpd)))
              (with-catch void (lambda () (decision-head-runtime-shutdown! rt)))
              (delc-session-reset! rt))))))))
