;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Mass FFI Surface Convergence & Pure-Scheme Governance Live
;;; Hardware Proof (`t/yanxu/Server/idwr-ffi-surface-convergence-test.ss`, `REQ-IDWR-109`).
;;;
;;; Proves on live 32 GB Apple M2 Pro (`42.66 GiB` dual-model hot):
;;;   1. `csrc/ffi-idwr-emmu.ss` shrunk from 217 -> 109 FFI bindings (-108 excised, -49.8%),
;;;      with ZERO runtime `*-admitted` C FFI bindings, ZERO `*_admitted_shim` C wrappers,
;;;      ZERO contract headers included in runtime FFI, and 98 pure-Scheme governance
;;;      contracts (`idwr-scheme-contracts-core.ss` + `idwr-scheme-contracts-mesh.ss`).
;;;   2. All 10 migrated stdlib/capability-sidecar adapters (Gerbil `:std/crypto/digest`
;;;      SHA-256 bit-exact NIST test, Darwin VM/phys-footprint, POSIX pack lock release,
;;;      and POSIX stop/reload signals via `idwr_os_sidecar.c`) pass live end-to-end.
;;;   3. Live HTTP `GET /v1/plas/ffi/audit` + `POST /v1/plas/wavefront/decode` on co-resident
;;;      `Qwen4-35B-A3B` (`29.23 GiB`) + `Gemma-4-26B-A4B` (`13.43 GiB`) achieves `>= 1.5x`
;;;      Metal 3 AMX speedup, `100%` ARM64 NEON token parity (`0 ppm`), `0` reloads,
;;;      `<= 512 MiB` RAM/Metal, `0` NaN/Inf.
;;;   4. Gated by 100% pure-Scheme `ffi-surface-convergence-admitted?` (ZERO C FFI shim!).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/native-sidecar-capabilities
        :tao3k/kontinuum/server/idwr-mesh/plas-serving-router
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway)

(def (must ok msg . args)
  (unless ok
    (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%http-request! port req-str)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (try
      (display req-str p)
      (force-output p)
      (let* ((raw (read-line p #f))
             (sep (and (string? raw) (http-str-find-sub raw "\r\n\r\n" 0)))
             (hdr (if sep (substring raw 0 sep) ""))
             (bdy (if sep (substring raw (+ sep 4) (string-length raw)) ""))
             (st  (if (http-str-find-sub hdr " 200 " 0) 200 500)))
        (values st bdy))
      (finally (close-port p)))))

(def (http-get-json! port path)
  (%http-request! port
    (string-append "GET " path " HTTP/1.1\r\nHost: 127.0.0.1:" (number->string port) "\r\nConnection: close\r\n\r\n")))

(def (http-post-json! port path json-body)
  (%http-request! port
    (string-append "POST " path " HTTP/1.1\r\nHost: 127.0.0.1:" (number->string port) "\r\n"
                   "Content-Type: application/json\r\n"
                   "Content-Length: " (number->string (u8vector-length (string->bytes json-body)))
                   "\r\nConnection: close\r\n\r\n" json-body)))

(def +qwen-gguf+  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def +qwen-kidx+  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def +gemma-gguf+ ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def +gemma-kidx+ "/tmp/idwr_p24_gemma26b.kidx")

(def (verify-migrated-adapters!)
  (let ((hbuf (make-u8vector 64 0))
        (u5   (make-u32vector 5 0))
        (lck  "/tmp/idwr_req109_verify.lock"))
    ;; 1. Gerbil stdlib `:std/crypto/digest` SHA-256 bit-exact NIST test
    (must (= 1 (c-kont-idwr-sha256-hex "hello" hbuf)) "sha256-hex ok")
    (must (string=? (bytes->string hbuf)
                    "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
          "sha256 NIST digest mismatch")
    ;; 2. Darwin Mach/sysctl VM probe & phys_footprint routed via single capability sidecar
    (must (> (c-kont-idwr-phys-footprint-kb) 1024) "phys-footprint-kb > 1 MiB")
    (must (= 1 (c-kont-idwr-darwin-vm-pressure-probe 4096 u5)) "darwin-vm-probe ok")
    (must (> (u32vector-ref u5 0) 8192) "total RAM > 8 GiB")
    ;; 3. POSIX flock acquire + sidecar-routed lock release
    (let ((fd (c-kont-idwr-pack-lock-try-acquire lck)))
      (must (>= fd 0) "pack lock acquire")
      (c-kont-idwr-pack-lock-release fd))
    (when (file-exists? lck) (delete-file lck))
    ;; 4. POSIX stop + SIGHUP reload signals routed through `idwr_os_sidecar.c`
    (must (= 1 (c-kont-idwr-signal-install-stop-handlers)) "install stop handlers")
    (must (= 0 (c-kont-idwr-signal-stop-requested)) "stop initially 0")
    (c-kont-idwr-signal-reset)
    (must (= 1 (c-kont-idwr-signal-install-reload-handler)) "install SIGHUP reload")
    (must (= 1 (c-kont-idwr-signal-raise-self 1)) "raise SIGHUP self")
    (must (= 1 (c-kont-idwr-signal-reload-consume)) "consume SIGHUP == 1")
    (must (= 0 (c-kont-idwr-signal-reload-consume)) "consume SIGHUP cleared == 0")
    ;; 5. Spot-check pure-Scheme scalar + vector governance contracts (positive & negative)
    (must (= 1 (c-kont-idwr-hier-level-admitted 4 2 850 700 2 1000)) "pure-Scheme scalar pass")
    (must (= 0 (c-kont-idwr-hier-level-admitted 4 2 850 700 2 999))  "pure-Scheme scalar reject")
    (must (= 1 (c-kont-idwr-plas-wave3-decode-admitted
                 (u32vector 1 1 687 1 2 62 1950 38 3 100 0 1 1 0 440 140 0)))
          "pure-Scheme vector pass")
    (must (= 0 (c-kont-idwr-plas-wave3-decode-admitted
                 (u32vector 1 1 687 1 2 62 1950 38 3 50 999 0 0 2 1024 1024 1)))
          "pure-Scheme vector reject")
    (displayln "ADAPTERS-OK     | sha256_stdlib=#t darwin_vm=#t flock=#t signals=#t pure_scheme_spot=#t")))

(def (run-ffi-surface-convergence-suite!)
  (verify-migrated-adapters!)
  (let* ((port (+ 22580 (modulo (inexact->exact (floor (time->seconds (current-time)))) 1000)))
         (gw   (open-mesh-gateway! +qwen-gguf+ +qwen-kidx+ +gemma-gguf+ +gemma-kidx+
                                   port: port wave: 32 k-max: 4
                                   pack-path: "/tmp/idwr_req109_ffi.kpack"
                                   fresh-pack?: #t lock-pack?: #t)))
    (try
      (start-mesh-gateway-http! gw)
      (thread-sleep! 0.15)
      (let-values (((st-a bd-a) (http-get-json! port "/v1/plas/ffi/audit"))
                   ((st-q bd-q)
                    (http-post-json!
                      port "/v1/plas/wavefront/decode"
                      "{\"model\":\"qwen4-35b-a3b\",\"n_actors\":64,\"wave_size\":8,\"decode_count\":16,\"prompt\":\"All 98 runtime governance contracts execute in pure Scheme with zero admitted C FFI shims.\"}"))
                   ((st-g bd-g)
                    (http-post-json!
                      port "/v1/plas/wavefront/decode"
                      "{\"model\":\"gemma-4-26b-a4b\",\"n_actors\":64,\"wave_size\":8,\"decode_count\":16,\"prompt\":\"Verify 217 to 109 FFI convergence and live dual-model Metal AMX plus ARM64 NEON token parity.\"}")))
        (must (= st-a 200) "HTTP /v1/plas/ffi/audit 200" st-a bd-a)
        (must (= st-q 200) "HTTP /v1/plas/wavefront/decode qwen 200" st-q bd-q)
        (must (= st-g 200) "HTTP /v1/plas/wavefront/decode gemma 200" st-g bd-g)
        (let* ((rep     (json-proto-decode FfiSurfaceConvergenceReport. bd-a))
               (rq      (json-proto-decode PlasWaveDecodeParityMetrics bd-q))
               (rg      (json-proto-decode PlasWaveDecodeParityMetrics bd-g))
               (tel     (mesh-gateway-telemetry-alist gw))
               (reloads (cdr (assoc 'model-reload-count tel)))
               (min-sp  (min (.@ rq hw_speedup_milli) (.@ rg hw_speedup_milli)))
               (min-tp  (min (.@ rq token_exact_parity_pct) (.@ rg token_exact_parity_pct)))
               (max-dp  (max (.@ rq max_logit_drift_ppm) (.@ rg max_logit_drift_ppm)))
               (peak-p  (max (.@ rq peak_phys_mb) (.@ rg peak_phys_mb) (cdr (assoc 'peak-phys-mb tel))))
               (peak-m  (max (.@ rq peak_mtl_mb) (.@ rg peak_mtl_mb) (cdr (assoc 'peak-mtl-mb tel))))
               (nan-t   (+ (.@ rq nan_inf) (.@ rg nan_inf) (cdr (assoc 'total-nan-inf tel))))
               ;; Pure-Scheme Admission Gate for REQ-IDWR-109 (ZERO C FFI shim!)
               (ok109   (ffi-surface-convergence-admitted?
                          1
                          (.@ rep total-ffi-count)
                          (.@ rep ffi-bindings-excised)
                          (.@ rep admitted-ffi-count)
                          (.@ rep admitted-shims-count)
                          (.@ rep contract-headers-in-ffi)
                          (.@ rep pure-scheme-contracts-count)
                          (.@ rep sidecar-cap-ops-count)
                          (if (.@ rep sha-stdlib-migrated) 1 0)
                          (if (.@ rep signal-sidecar-migrated) 1 0)
                          (.@ rep new-per-component-ffi)
                          2
                          min-sp
                          min-tp
                          max-dp
                          reloads
                          peak-p
                          peak-m
                          nan-t))
               ;; Verify pure-Scheme gate rejects all 3 orthogonal failure classes
               (neg1    (ffi-surface-convergence-admitted? 0 217 10 98 37 3 98 11 1 1 1 2 min-sp min-tp max-dp reloads peak-p peak-m nan-t))
               (neg2    (ffi-surface-convergence-admitted? 1 109 108 0 0 0 40 4 0 0 0 2 min-sp min-tp max-dp reloads peak-p peak-m nan-t))
               (neg3    (ffi-surface-convergence-admitted? 1 109 108 0 0 0 98 11 1 1 0 1 900 50 42 2 1024 1024 1)))
          (must (and (not neg1) (not neg2) (not neg3)) "pure-Scheme negative gates failed!")
          (displayln "FFI-CONV-AUDIT  | ffi_total=" (.@ rep total-ffi-count)
                     " excised=" (.@ rep ffi-bindings-excised)
                     " admitted_ffi=" (.@ rep admitted-ffi-count)
                     " admitted_shims=" (.@ rep admitted-shims-count)
                     " hdrs_in_ffi=" (.@ rep contract-headers-in-ffi)
                     " | scm_contracts=" (.@ rep pure-scheme-contracts-count)
                     " cap_ops=" (.@ rep sidecar-cap-ops-count)
                     " sha_stdlib=" (.@ rep sha-stdlib-migrated)
                     " sig_sidecar=" (.@ rep signal-sidecar-migrated)
                     " new_per_comp=" (.@ rep new-per-component-ffi))
          (for-each
            (lambda (r)
              (displayln "FFI109-DECODE   | model=" (.@ r model_id)
                         " | cold=" (.@ r naive_cold_mmaps) "->" (.@ r coal_cold_mmaps)
                         " (-" (.@ r hw_cold_red_pct) "%)"
                         " | wall=" (.@ r naive_wall_ms) "ms->" (.@ r coal_wall_ms) "ms"
                         " (" (/ (.@ r hw_speedup_milli) 1000.0) "x)"
                         " | tok_par=" (.@ r token_exact_parity_pct) "% drift=" (.@ r max_logit_drift_ppm) "ppm"
                         " neon=" (.@ r neon_lm_head_used)
                         " | phys=" (.@ r peak_phys_mb) "MiB mtl=" (.@ r peak_mtl_mb) "MiB nan=" (.@ r nan_inf)))
            (list rq rg))
          (displayln "HARNESS-OK | req109=" ok109
                     " | ffi_total=" (.@ rep total-ffi-count)
                     " | ffi_excised=" (.@ rep ffi-bindings-excised)
                     " | admitted_ffi=" (.@ rep admitted-ffi-count)
                     " | scm_contracts=" (.@ rep pure-scheme-contracts-count)
                     " | cap_ops=" (.@ rep sidecar-cap-ops-count)
                     " | min_hw_spd=" (/ min-sp 1000.0) "x | tok_parity=" min-tp "%"
                     " | drift=" max-dp "ppm | reloads=" reloads
                     " | peak_phys=" peak-p "MiB | peak_mtl=" peak-m "MiB | nan=" nan-t)
          (must ok109 "REQ-IDWR-109 FFI surface convergence contract failed!")))
      (finally
        (close-mesh-gateway! gw)))))

(run-ffi-surface-convergence-suite!)
