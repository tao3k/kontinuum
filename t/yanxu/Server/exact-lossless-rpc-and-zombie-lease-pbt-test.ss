;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Exact-Lossless RPC Forwarding & Zombie-PID UMA Lease Reclamation PBT Suite:
;;;   1. HTTP `thinking_mode: "exact-lossless"` normalization & RPC word-12 flag round-trip;
;;;   2. `stability-think-force-close-admissible?` exact-lossless firewall vs default mode;
;;;   3. `ect-stream-create-guard` exact-lossless ThinkTrap bypass while preserving explicit budgets;
;;;   4. macOS/Linux zombie (`STAT=Z`/`X`) PID detection & live UMA primary lease reaping.

(import :std/test
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/stream-guard
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-stability-stepper
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/chat-session-orchestrator)

(export exact-lossless-rpc-and-zombie-lease-pbt-test)

(def (%mk-tel total avail gpu-cap)
  (make-host-memory-telemetry
    total avail avail 4096 0 0 0 0 0 0 50 gpu-cap 0 0 0 0 12 8 4 #t))

(def exact-lossless-rpc-and-zombie-lease-pbt-test
  (test-suite "Exact-Lossless RPC Forwarding & Zombie-PID UMA Lease Reclamation"

    (test-case "Gateway thinking_mode normalization and RPC stream-flag wire round-trip"
      (check (chat-session-resolve-exact-lossless? (hash ("thinking_mode" "exact-lossless")) #f) => #t)
      (check (chat-session-resolve-exact-lossless? (hash ("thinking_mode" "EXACT_LOSSLESS")) #f) => #t)
      (check (chat-session-resolve-exact-lossless? (hash ("thinking-mode" "exact-lossless")) #f) => #t)
      (check (chat-session-resolve-exact-lossless? (hash) (hash ("thinking_mode" "exact-lossless"))) => #t)
      (check (chat-session-resolve-exact-lossless? (hash ("thinking_mode" 'exact-lossless)) #f) => #t)
      (check (chat-session-resolve-exact-lossless? (hash ("thinking_mode" "certified-shortcircuit")) #f) => #f)
      (check (chat-session-resolve-exact-lossless? (hash) #f) => #f)
      ;; RPC word-12 flag round-trip + legacy 0 compatibility
      (check (full-rt-encode-stream-flags #f) => 0)
      (check (full-rt-encode-stream-flags #t) => +stream-flag-exact-lossless+)
      (check (full-rt-stream-flags-exact-lossless? 0) => #f)
      (check (full-rt-stream-flags-exact-lossless? (full-rt-encode-stream-flags #t)) => #t)
      (check (full-rt-stream-flags-exact-lossless? (full-rt-encode-stream-flags #f)) => #f))

    (test-case "Stability think-close firewall under exact-lossless vs default mode"
      ;; Under exact-lossless: neither bt-fold nor any structural-skeleton stall count may force-close
      (for-each
        (lambda (st)
          (check (stability-think-force-close-admissible? #t #t #t #t #t #f st #t) => #f)
          (check (stability-think-force-close-admissible? #t #t #f #f #t #f st #t) => #f))
        '(0 1 2 3 4 5 6 8 12))
      ;; Catastrophic unrecoverable hard-stop remains fail-safe
      (check (stability-think-force-close-admissible? #t #t #f #f #f #t 0 #t) => #t)
      ;; Outside think or missing close-tok always #f
      (check (stability-think-force-close-admissible? #f #t #t #t #t #t 8 #t) => #f)
      (check (stability-think-force-close-admissible? #t #t #t #t #t #t 8 #f) => #f)
      ;; Default mode preserves legacy bt-fold and c-close behavior
      (check (stability-think-force-close-admissible? #t #f #t #f #f #f 0 #t) => #t)
      (check (stability-think-force-close-admissible? #t #f #f #t #t #f 1 #t) => #t)
      (check (stability-think-force-close-admissible? #t #f #f #t #f #f 3 #t) => #t)
      (check (stability-think-force-close-admissible? #t #f #f #f #f #f 5 #t) => #t))

    (test-case "ect-stream-create-guard respects exact-lossless firewall and prefers paragraph breaks in grace window"
      (let* ((probe (lambda (th?) (if th? '(1 2 3 10) '(1 2 3 10 11))))
             (dec   (lambda (ts) (cond ((equal? ts '(10)) "<think>")
                                       ((equal? ts '(11)) "</think>")
                                       (else "tok"))))
             (g-el  (ect-stream-create-guard
                      'prog-el #t 1 probe dec
                      max-think-budget-opt: 120
                      max-tokens-opt: 512
                      exact-lossless?: #t))
             (g-def (ect-stream-create-guard
                      'prog-def #t 1 probe dec
                      max-think-budget-opt: 120
                      max-tokens-opt: 512
                      exact-lossless?: #f))
             (g-par (ect-stream-create-guard
                      'prog-par #t 1 probe dec
                      max-think-budget-opt: 512
                      max-tokens-opt: 1024
                      exact-lossless?: #t)))
        ;; Feed 60 low-entropy tokens with clause breaks:
        ;; default certified-shortcircuit fires early; exact-lossless MUST NOT fire before soft budget!
        (do ((i 0 (fx+ i 1))) ((fx>= i 60))
          (ect-stream-observe-token! g-el  (+ 100 i) "step.\n" #t)
          (ect-stream-observe-token! g-def (+ 100 i) "step.\n" #t))
        (check (ect-stream-force-close-ready? g-def) => #t)
        (check (ect-stream-force-close-ready? g-el)  => #f)
        ;; Continuing past explicit budget (120) still enforces bounded headroom cleanly
        (do ((i 60 (fx+ i 1))) ((fx>= i 125))
          (ect-stream-observe-token! g-el (+ 100 i) "step.\n" #t))
        (check (ect-stream-force-close-ready? g-el) => #t)
        ;; Inside first half of grace window (soft=448..479 for budget=512, grace=64), single-newline
        ;; bullet lines do NOT trigger mid-list forced close, while a paragraph break "\n\n" does!
        (do ((i 0 (fx+ i 1))) ((fx>= i 460))
          (ect-stream-observe-token! g-par (+ 200 i) "  * bullet\n" #f))
        (check (ect-stream-force-close-ready? g-par) => #f)
        (ect-stream-observe-token! g-par 999 "\n\n" #f)
        (check (ect-stream-force-close-ready? g-par) => #t)
        ;; For large budgets (>= 768, e.g. 1280), proportional grace=128 gives 64 tok paragraph window
        ;; (1152..1215) followed by 32 tok newline window (1216..1247) so mid-word hard cuts are avoided!
        (let ((g-big (ect-stream-create-guard
                       'prog-big #t 1 probe dec
                       max-think-budget-opt: 1280
                       max-tokens-opt: 2560
                       exact-lossless?: #t)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 1210))
            (ect-stream-observe-token! g-big (+ 300 i) "  * bullet\n" #f))
          (check (ect-stream-force-close-ready? g-big) => #f)
          ;; Entering newline fallback tier (>= 1216) closes cleanly on a single newline before hard=1280
          (do ((i 1210 (fx+ i 1))) ((fx>= i 1217))
            (ect-stream-observe-token! g-big (+ 300 i) "  * bullet\n" #f))
          (check (ect-stream-force-close-ready? g-big) => #t))))

    (test-case "Pure BSD/macOS and Linux procfs zombie state classifiers"
      (check (host-uma-pid-stat-zombie? "Z") => #t)
      (check (host-uma-pid-stat-zombie? "  Z+\n") => #t)
      (check (host-uma-pid-stat-zombie? "ZN") => #t)
      (check (host-uma-pid-stat-zombie? "X") => #t)
      (check (host-uma-pid-stat-zombie? "S+") => #f)
      (check (host-uma-pid-stat-zombie? "R") => #f)
      (check (host-uma-pid-stat-zombie? "   \n") => #f)
      (check (host-uma-procfs-stat-zombie? "13615 (gxi) Z 1 13615 13615 0 -1") => #t)
      (check (host-uma-procfs-stat-zombie? "13615 (worker (metal)) Z 1 13615") => #t)
      (check (host-uma-procfs-stat-zombie? "13615 (worker) X 1 13615") => #t)
      (check (host-uma-procfs-stat-zombie? "13616 (worker (metal)) S 1 13616") => #f)
      (check (host-uma-procfs-stat-zombie? "13616 (Z-proc) R 1 13616") => #f))

    (test-case "macOS zombie primary lease is automatically reaped while live primary retains exclusion"
      (let* ((tel-idle (%mk-tel 32768 28000 21845))
             (dir      "hermetic-uma-zombie-macos")
             (lpath    (string-append dir "/uma-ledger.dat"))
             (zombie-ledger
               "ACTIVE|uma-13615-1|13615|primary|14746|512|15258|gemma4|1700000000\n")
             (live-ledger
               "ACTIVE|uma-13616-1|13616|primary|14746|512|15258|gemma4|1700000000\n")
             (hstore (make-hermetic-host-storage-capability
                       (list (cons "/bin/ps" (string->bytes "stub"))
                             (cons lpath (string->bytes zombie-ledger)))))
             (htel   (make-hermetic-host-os-telemetry-capability
                       'macos-zombie-test
                       os-kind: 'macos
                       system-os-tag: 'darwin24))
             (hproc  (make-hermetic-host-process-capability
                       'macos-zombie-proc
                       pid: 20001
                       signal-pid!: (lambda (p _s) (or (= p 13615) (= p 13616)))
                       run-capture: (lambda (_exe args _in _err _to)
                                      (let ((pstr (if (and (list? args) (fx>= (length args) 4))
                                                    (list-ref args 3) "")))
                                        (cond
                                          ((string=? pstr "13615") (values 0 "Z+\n" #f))
                                          ((string=? pstr "13616") (values 0 "S+\n" #f))
                                          (else (values 1 "" #f))))))))
        (with-host-storage-capability hstore
          (lambda ()
            (with-host-os-telemetry-capability htel
              (lambda ()
                (with-host-process-capability hproc
                  (lambda ()
                    ;; 13615 returns kill(0)=ok AND ps STAT=Z+ -> DEAD; 13616 returns S+ -> ALIVE!
                    (check (host-uma-pid-alive? 13615) => #f)
                    (check (host-uma-pid-alive? 13616) => #t)
                    ;; Acquiring primary reaps zombie PID 13615 automatically and admits immediately!
                    (let ((hdl (host-uma-acquire-model-lease!
                                 "gemma4.gguf" 4096
                                 lease-dir: dir wait-timeout-s: 0.0
                                 role-override: 'primary total-mib-override: 15258
                                 telemetry-fn: (lambda () tel-idle)
                                 peer-scan-fn: (lambda (_s _k) '()))))
                      (check (host-uma-lease-handle? hdl) => #t)
                      (check (host-uma-release-model-lease! hdl) => #t))
                    ;; Write live foreign primary 13616 -> MUST NOT be reaped; second primary fails closed!
                    (host-storage-call-with-output-file lpath (lambda (p) (display live-ledger p)))
                    (let-values (((acts _w) (host-uma-inspect-live-ledger lease-dir: dir)))
                      (check (length acts) => 1)
                      (check (host-uma-process-reservation-pid (car acts)) => 13616))
                    (check-exception
                      (host-uma-acquire-model-lease!
                        "gemma4.gguf" 4096
                        lease-dir: dir wait-timeout-s: 0.0
                        role-override: 'primary total-mib-override: 15258
                        telemetry-fn: (lambda () tel-idle)
                        peer-scan-fn: (lambda (_s _k) '()))
                      (lambda (_e) #t))))))))
        ;; Linux procfs zombie check
        (let* ((lstore (make-hermetic-host-storage-capability
                         (list (cons "/hermetic/proc/13615/stat"
                                     (string->bytes "13615 (worker (gpu)) Z 1 13615"))
                               (cons "/hermetic/proc/13616/stat"
                                     (string->bytes "13616 (worker (gpu)) S 1 13616")))))
               (ltel   (make-hermetic-host-os-telemetry-capability
                         'linux-zombie-test
                         os-kind: 'linux
                         system-os-tag: 'linux-gnu
                         procfs-root: "/hermetic/proc")))
          (with-host-storage-capability lstore
            (lambda ()
              (with-host-os-telemetry-capability ltel
                (lambda ()
                  (with-host-process-capability hproc
                    (lambda ()
                      (check (host-uma-pid-alive? 13615) => #f)
                      (check (host-uma-pid-alive? 13616) => #t))))))))))))
