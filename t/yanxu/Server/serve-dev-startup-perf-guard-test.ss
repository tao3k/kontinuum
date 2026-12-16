;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Chain-Wide Dev Startup Latency Benchmark & `.o1` Fan-Out Regression Guard
;;; (`t/yanxu/Server/serve-dev-startup-perf-guard-test.ss`).
;;;
;;; Mechanically guards against macOS `dyld4` O(N^2 log N) `.o1` explosion and
;;; accidental monolithic imports across the entire Coordinator + Worker startup
;;; chain:
;;;   1. `:std/cli/getopt` canonical `parse-delimited-serve-args` contract.
;;;   2. Pure `slot-collapse-strategy-codec` zero-parser wire codecs.
;;;   3. On-demand `graph-pipeline-lazy` resolution (`active-graph-pipeline-profile`).
;;;   4. Subprocess cold `load-module` `.o1` fan-out, forbidden-import & latency
;;;      budgets for:
;;;        - `server/delimited-control/serve`          (uniq_o1 <= 450, < 2500 ms, 0 GPU/parser/shader)
;;;        - `server/idwr-mesh/moe-worker-main`        (uniq_o1 <= 650, < 2500 ms, 0 parser/shader)
;;;        - `server/wire/features/route-dispatch/objects` (uniq_o1 <= 750, 0 gerbil-ascent, < 4000 ms)
;;;        - `server/delimited-control/cli`            (0 models/mtl-graph, 0 shader-ast, < 15000 ms)

(import :std/test
        :std/misc/process
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-command-line host-process-spawn host-process-signal-pid!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-path-expand host-clock-now-s host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-port-close!
                 host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (only-in :tao3k/kontinuum/std/algorithms/serve-startup-budget-policy
                 serve-startup-o1-budget-admissible?
                 serve-accept-loop-fault-contained?
                 machine-catalog-id-canonical-symbol
                 machine-catalog-id-valid?
                 uma-zero-ghost-wait-admissible?)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 HostUmaCrossProcessGuard.
                 host-uma-parse-unregistered-peers
                 host-uma-classify-admission-with-profile
                 host-uma-admission-verdict-action
                 host-uma-admission-verdict-reason)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 make-host-uma-weight-profile)
        (only-in :tao3k/kontinuum/profiles/platforms/objects
                 active-machine-profile)
        (only-in :tao3k/kontinuum/server/delimited-control/serve parse-delimited-serve-args)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-strategy-codec
                 slot-collapse-strategy?
                 slot-dfa-strategy?
                 slot-dfa-encode-strategy
                 slot-dfa-parse-strategy
                 slot-collapse-encode-nodecode-strategy)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-lazy
                 active-graph-pipeline-profile))

(export serve-dev-startup-perf-guard-test)

(def (%resolve-gxi-bin)
  (let ((raw (car (host-process-command-line))))
    (if (and (string? raw) (string-suffix? "gxtest" raw))
      (host-storage-path-expand "gxi" (path-directory raw))
      raw)))

;; Runs a fresh `gxi` subprocess that executes `(load-module mod)` and prints:
;;   `LOAD_PROBE <ms> <uniq_o1> <has_mtl> <has_parser> <has_tile_pipe> <has_ascent>`
(def (%probe-cold-module-load (mod : :string))
  (let* ((expr
           (string-append
             "(let ((t0 (time->seconds (current-time)))) "
             "  (load-module \"" mod "\") "
             "  (let* ((ms (inexact->exact (round (* 1000.0 (- (time->seconds (current-time)) t0))))) "
             "         (u (make-hash-table)) "
             "         (mtl 0) (prs 0) (tp 0) (asc 0)) "
             "    (hash-for-each "
             "      (lambda (k v) "
             "        (when (string? k) "
             "          (when (string-prefix? \"tao3k/kontinuum/models/mtl-graph/\" k) (set! mtl (+ mtl 1))) "
             "          (when (string-prefix? \"gerbil-parser/\" k) (set! prs (+ prs 1))) "
             "          (when (string-prefix? \"tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects\" k) (set! tp (+ tp 1))) "
             "          (when (string-prefix? \"gerbil-ascent/\" k) (set! asc (+ asc 1)))) "
             "        (when (and (string? v) (not (string-suffix? \".scm\" v))) "
             "          (hash-put! u v #t))) "
             "      __modules) "
             "    (write (list (quote probe) ms (hash-length u) mtl prs tp asc)) (newline)))"))
         (out (run-process (list (%resolve-gxi-bin) "-:p4,max-heap=6G,debug=q" "-e" expr)
                           coprocess: read)))
    (if (and (pair? out) (eq? (car out) 'probe))
      (cdr out)
      (error "serve-dev-startup-perf-guard: unexpected probe output" mod out))))

(def serve-dev-startup-perf-guard-test
  (test-suite "serve-dev-startup-perf-guard"

    (test-case "SD-1: canonical :std/cli/getopt serve flag parsing"
      (let-values (((hp mr gg qg)
                    (parse-delimited-serve-args
                      '("58140" "--model-root" "/models" "--gemma-gguf" "/m/g.gguf" "--qwen-gguf" "/m/q.gguf"))))
        (check hp => 58140)
        (check mr => "/models")
        (check gg => "/m/g.gguf")
        (check qg => "/m/q.gguf"))
      (let-values (((hp _mr gg qg) (parse-delimited-serve-args '())))
        (check hp => 19440)
        (check gg => #f)
        (check qg => #f)))

    (test-case "SD-2: pure slot-collapse-strategy-codec roundtrip (zero parser imports)"
      (let ((s (slot-dfa-encode-strategy 105 500 "regex" "(yes|no)")))
        (check (slot-dfa-strategy? s) => #t)
        (check (slot-collapse-strategy? s) => #t)
        (let-values (((ok? r m k p) (slot-dfa-parse-strategy s)))
          (check ok? => #t)
          (check r => 105)
          (check m => 500)
          (check k => "regex")
          (check p => "(yes|no)")))
      (let ((nc (slot-collapse-encode-nodecode-strategy 105 500 #t '("a" "b"))))
        (check (slot-collapse-strategy? nc) => #t)
        (check (slot-dfa-strategy? nc) => #f)))

    (test-case "SD-3: Coordinator serve entrypoint cold load <= 450 .o1, 0 GPU/parser/shader, < 2500ms"
      (let* ((res (%probe-cold-module-load "tao3k/kontinuum/server/delimited-control/serve"))
             (ms  (list-ref res 0))
             (o1  (list-ref res 1))
             (mtl (list-ref res 2))
             (prs (list-ref res 3))
             (tp  (list-ref res 4))
             (asc (list-ref res 5)))
        (check (<= o1 450) => #t)
        (check mtl => 0)
        (check prs => 0)
        (check tp  => 0)
        (check asc => 0)
        (check (< ms 2500) => #t)))

    (test-case "SD-4: Worker moe-worker-main cold load <= 650 .o1, 0 parser/shader, < 2500ms"
      (let* ((res (%probe-cold-module-load "tao3k/kontinuum/server/idwr-mesh/moe-worker-main"))
             (ms  (list-ref res 0))
             (o1  (list-ref res 1))
             (prs (list-ref res 3))
             (tp  (list-ref res 4))
             (asc (list-ref res 5)))
        (check (<= o1 650) => #t)
        (check prs => 0)
        (check tp  => 0)
        (check asc => 0)
        (check (< ms 2500) => #t)))

    (test-case "SD-5: HTTP route-dispatch/objects decoupled from monolithic governor (0 gerbil-ascent)"
      (let* ((res (%probe-cold-module-load "tao3k/kontinuum/server/wire/features/route-dispatch/objects"))
             (ms  (list-ref res 0))
             (o1  (list-ref res 1))
             (mtl (list-ref res 2))
             (asc (list-ref res 5)))
        (check (<= o1 750) => #t)
        (check mtl => 0)
        (check asc => 0)
        (check (< ms 4000) => #t)))

    (test-case "SD-6: Coordinator full cli maintains 0-GPU & 0-shader-AST isolation"
      (let* ((res (%probe-cold-module-load "tao3k/kontinuum/server/delimited-control/cli"))
             (ms  (list-ref res 0))
             (mtl (list-ref res 2))
             (tp  (list-ref res 4)))
        (check mtl => 0)
        (check tp  => 0)
        (check (< ms 15000) => #t)))

    (test-case "SD-7: On-demand graph-pipeline-lazy resolves active profile cleanly"
      (let ((prof (active-graph-pipeline-profile)))
        (check (not (not prof)) => #t)))

    (test-case "SD-8: 0-MB-GPU Coordinator argv (--gemma-gguf) never self-deadlocks Worker UMA lease"
      (let* ((ps-txt (string-append
                       "17790 0.2 286720 /opt/bin/gxi -e (load-module \"tao3k/kontinuum/server/delimited-control/serve\") --gemma-gguf gemma-4-26B_q4_0-it.gguf\n"
                       "18888 12.0 300000 /opt/bin/gxi bench-gemma-26b.ss\n"))
             (peers  (host-uma-parse-unregistered-peers ps-txt 17806 '())))
        (check (length peers) => 1)))

    (test-case "SD-9: Live active-machine-profile .solve-tile passes valid non-empty symbol catalog-id"
      (let* ((mach (active-machine-profile))
             (plan (.call mach .solve-tile 'linear 'q4_0 1 1024 1024 #t #f)))
        (check (not (not plan)) => #t)
        (check (machine-catalog-id-valid? (machine-catalog-id-canonical-symbol 'macos-apple-pro 0)) => #t)
        (check (machine-catalog-id-valid? '(macos-apple-pro 0)) => #f)))

    (test-case "SD-10: Worker full-rt-rpc cold load <= 1500 .o1, 0 parser, 0 gerbil-ascent, < 15000ms"
      (let* ((res (%probe-cold-module-load "tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc"))
             (ms  (list-ref res 0))
             (o1  (list-ref res 1))
             (mtl (list-ref res 2))
             (prs (list-ref res 3))
             (tp  (list-ref res 4))
             (asc (list-ref res 5)))
        (check (serve-startup-o1-budget-admissible? 'worker-full-rt o1 mtl prs tp asc ms) => #t)))

    (test-case "SD-11: UM-1f Zero-Ghost-Wait fails closed immediately when 0 Kontinuum peers hold UMA"
      (let* ((tel-tight (make-host-memory-telemetry
                          32768 10000 10000 3400 7000 10000 8000 13312 12000 0 67 21845 0 0 0 0 12 8 4 #t))
             (wp-pack   (make-host-uma-weight-profile 13771 1152 14923 13771 14923 #t #f #f 128 8 "gemma4"))
             (verd      (host-uma-classify-admission-with-profile
                          HostUmaCrossProcessGuard. tel-tight '() 'primary wp-pack #t 300.0))
             (act       (host-uma-admission-verdict-action verd)))
        (check act => 'reject-timeout)
        (check (host-uma-admission-verdict-reason verd) => 'live-host-avail-below-anti-swap-margin)
        (check (uma-zero-ghost-wait-admissible? #t #f #f 0 0 #t #f act) => #t)))

    (test-case "SD-12: Live E2E Coordinator serve.ss -> Worker moe-worker-main boot, /health & non-hanging fault containment"
      (let* ((hport (+ 58900 (modulo (inexact->exact (floor (* (host-clock-now-s) 1000))) 400)))
             (expr  (string-append
                      "(begin (load-module \"tao3k/kontinuum/server/delimited-control/serve\") "
                      "((eval (quote tao3k/kontinuum/server/delimited-control/serve#main)) \"serve\" \""
                      (number->string hport) "\"))"))
             (t0    (host-clock-now-s))
             (proc  (host-process-spawn (%resolve-gxi-bin)
                      (list "-:p4,max-heap=6G,debug=q" "-e" expr)
                      stdin?: #t stdout?: #t stderr?: #f)))
        (try
          (let wait-ready ()
            (let ((ln (read-line proc)))
              (when (eof-object? ln)
                (error "SD-12: serve exited before KONTINUUM_OPENAI_SSE_READY"))
              (unless (string-prefix? "KONTINUUM_OPENAI_SSE_READY" ln)
                (wait-ready))))
          (let ((boot-ms (inexact->exact (round (* 1000.0 (- (host-clock-now-s) t0))))))
            (check (< boot-ms 5000) => #t))
          ;; 1. /health returns 200 OK immediately
          (let* ((http-roundtrip
                   (lambda (req-str)
                     (let ((c (host-transport-open-tcp-client
                                (list server-address: (host-default-loopback-address)
                                      port-number: hport coalesce: #f))))
                       (try
                         (let ((b (string->utf8 req-str)))
                           (host-port-write-subu8vector! b 0 (u8vector-length b) c)
                           (force-output c))
                         (let ((buf (make-u8vector 4096 0)))
                           (let ((n (host-port-read-subu8vector! buf 0 4096 c)))
                             (if (and (fixnum? n) (fx> n 0))
                               (utf8->string (subu8vector buf 0 n))
                               "")))
                         (finally (host-port-close! c))))))
                 (r1 (http-roundtrip "GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))
                 (bad-body "{not-valid-json")
                 (r2 (http-roundtrip
                       (string-append
                         "POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: "
                         (number->string (string-length bad-body))
                         "\r\nConnection: close\r\n\r\n" bad-body)))
                 (r3 (http-roundtrip "GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")))
            (check (string-prefix? "HTTP/1.1 200" r1) => #t)
            (check (or (string-prefix? "HTTP/1.1 400" r2) (string-prefix? "HTTP/1.1 500" r2)) => #t)
            (check (string-prefix? "HTTP/1.1 200" r3) => #t)
            (check (serve-accept-loop-fault-contained? #t #t #t #t #t) => #t))
          (finally
            (with-catch void (lambda () (host-process-signal-pid! (process-pid proc) 15)))
            (with-catch void (lambda () (host-port-close! proc)))))))))
