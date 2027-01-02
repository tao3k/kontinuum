;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite mirroring `ZeroSpawnEgressTileQuantumAndHttpBridgeLaw.lean`
;;; and `zero_spawn_egress_tile_quantum_and_http_bridge_spec.qnt`:
;;;   1. Zero-Spawn Inline Loopback Wave Egress policy (`egress-use-inline-write?`)
;;;   2. Exact Hardware-Tier Tile Quantum Ceiling & Dark-Slot Fill (`dflash-exact-tile-quantum-ceiling`)
;;;   3. Native Gerbil `:std/net/http/server` Response Sink Bridge (`mesh-http-response-sink` +
;;;      `http-write-json-response` / `http-write-text-response` / `http-req-header`)

(import :std/test
        :std/encoding/json
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(export zero-spawn-egress-tile-quantum-and-http-bridge-pbt-test)

(def zero-spawn-egress-tile-quantum-and-http-bridge-pbt-test
  (test-suite "Zero-Spawn Loopback Egress, Exact Tile Quantum Ceiling & Gerbil HTTP Sink Bridge"

    (test-case "Section 1: Zero-spawn inline loopback wave egress admission law"
      (check +egress-inline-write-cap+ => 4096)
      ;; Single-processor workers (`procs <= 1`) ALWAYS write inline regardless of wave size
      (for-each
        (lambda (wlen)
          (check (egress-use-inline-write? wlen 1) => #t)
          (check (egress-use-inline-write? wlen 0) => #t))
        '(64 256 1024 4096 8192 24576))
      ;; Small decode waves (`wlen <= 4096`) ALWAYS write inline on ANY core count
      (for-each
        (lambda (wlen)
          (check (egress-use-inline-write? wlen 4) => #t)
          (check (egress-use-inline-write? wlen 12) => #t))
        '(1 64 256 1024 4096))
      ;; Large multi-core bursts (`procs > 1 && wlen > 4096`) still use async double-buffered egress
      (check (egress-use-inline-write? 4097 4) => #f)
      (check (egress-use-inline-write? 16384 8) => #f))

    (test-case "Section 2: Exact hardware-tier tile quantum ceiling & dark-slot fill"
      ;; k = 3 aligns strictly to bucket 4 (`hwTauBucket 3 == hwTauBucket 4 == 4`)
      (check (dflash-exact-tile-quantum-ceiling 3 8) => 4)
      (check (dflash-exact-tile-quantum-ceiling 3 4) => 4)
      (check (dflash-exact-tile-quantum-ceiling 3 3) => 3)
      (check (dflash-hw-tau-bucket 3) => (dflash-hw-tau-bucket 4))
      ;; Same-tier buckets `5..7 -> 8` and `9..15 -> 16`
      (for-each
        (lambda (k)
          (check (dflash-exact-tile-quantum-ceiling k 8) => 8)
          (check (dflash-hw-tau-bucket k) => (dflash-hw-tau-bucket 8)))
        '(5 6 7))
      (for-each
        (lambda (k)
          (check (dflash-exact-tile-quantum-ceiling k 16) => 16)
          (check (dflash-hw-tau-bucket k) => (dflash-hw-tau-bucket 16)))
        '(9 10 11 12 13 14 15))
      ;; Never exceeds `added`
      (check (dflash-exact-tile-quantum-ceiling 5 6) => 6)
      (check (dflash-exact-tile-quantum-ceiling 10 12) => 12)
      ;; Live `dflash-build-entropy-tree!` with real stepped M2 Pro tau (1.43 / 1.94 / 2.38):
      ;; never leaves slot #4 dark when slot #4 has positive survival and `tau(4) == tau(3)`!
      (let* ((bd 8)
             (ht (u32vector 10 11  20 21  30 31  40 41  50 51  60 61  70 71  80 81))
             (hm (f32vector 1.0 0.0 0.0 0.0
                            0.90 0.05 0.0 0.0
                            0.85 0.05 0.0 0.0
                            0.80 0.05 0.0 0.0
                            0.30 0.02 0.0 0.0
                            0.10 0.01 0.0 0.0
                            0.05 0.01 0.0 0.0
                            0.05 0.01 0.0 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1))
             (tau-fn (lambda (B) (dflash-stepped-tau-for-width B 1.43 1.94 2.38 2.95))))
        (let-values (((vn _br _el)
                      (dflash-build-entropy-tree! 10 ht hm bd ot op 8 1.5 20.0 tau-fn #f #f 0.02 0.45 1.0 65536 #f #t)))
          ;; Must NEVER stop at `vn = 3` (leaving slot 4 dark inside bucket 4!)
          (check (fx>= vn 4) => #t))))

    (test-case "Section 3: Native Gerbil HTTP response sink bridge & dynamic header lookup"
      ;; Native hermetic HTTP response receives status, headers, and UTF-8 JSON body directly
      (let* ((resp (make-hermetic-http-response))
             (sink (make-mesh-http-response-sink resp)))
        (check (mesh-http-response-sink? sink) => #t)
        (http-write-json-response sink "200 OK"
          (hash ("status" "ok") ("engine" "gerbil-stdlib"))
          extra-headers: '(("X-Test-Header" . "verified")))
        (check (host-http-status-code (hermetic-http-response-status resp)) => 200)
        (let ((parsed (http-json-parse (hermetic-http-response-body-string resp))))
          (check (hash-get parsed "status") => "ok")
          (check (hash-get parsed "engine") => "gerbil-stdlib")))
      ;; Native text response bridge
      (let* ((resp (make-hermetic-http-response))
             (sink (make-mesh-http-response-sink resp)))
        (http-write-text-response sink "503 Service Unavailable" "text/plain" "unavailable")
        (check (host-http-status-code (hermetic-http-response-status resp)) => 503)
        (check (hermetic-http-response-body-string resp) => "unavailable"))
      ;; Dynamic native header-lookup closure in `http-req-header`
      (let ((req (list "POST /v1/responses HTTP/1.1" "{}" #f
                       (lambda (nm def)
                         (if (string-ci=? nm "X-Priority") "critical" def)))))
        (check (http-req-header req "X-Priority" "standard") => "critical")
        (check (http-req-header req "X-Missing" "standard") => "standard")))))
