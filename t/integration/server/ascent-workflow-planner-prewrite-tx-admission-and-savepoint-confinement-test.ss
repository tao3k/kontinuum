;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 103 (`ADR-0176`, `REQ-JPROTO-86..90`) live end-to-end & red-team test:
;;;   - REQ-JPROTO-86: Pure-Scheme `:gerbil-ascent` stratified workflow-DAG schedule
;;;     cross-oracle, ready/blocked frontier engine & `schedule-epistemic-subgraph`
;;;     wiring (cycle parity, post-break acyclicity, topological order, tenant isolation).
;;;   - REQ-JPROTO-87: Live pre-write Ascent patch-DAG admission gate
;;;     (`tx-plan-admit-with-ascent`) blocking unsafe paths, cycles & multi-writer
;;;     conflicts BEFORE disk mutation in `run-nested-spec-code-coevo!`.
;;;   - REQ-JPROTO-88: Complete savepoint workspace confinement (`make-savepoint-workspace`,
;;;     `sp-ws-write!`, `sp-ws-rollback-top!`, `sp-ws-commit-all!`) blocking `../`,
;;;     absolute paths, NUL/backslash/colon, and live symlink escapes; zero `%sp-join`.
;;;   - REQ-JPROTO-89: Bounded TCP `fast-rpc` frame admission (`<= 1 MiB` pre-alloc)
;;;     proven live against a forged 512 MiB TCP frame header on `spawn-idwr-tcp-bridge!`,
;;;     plus collision-free Actor-Fanout parallel `clang` verifier tmp paths.
;;;   - REQ-JPROTO-90: Upstream `plas-policy-evolution.ss` zero-alloc closure &
;;;     repo-wide hygiene preservation (`BARE_SC=0`, `build.ss <= 60L`, `< 800L`).

(import :std/test
        (only-in :clan/poo/object .o .call)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor
        :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles
        :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx
        :tao3k/kontinuum/server/actor-protocol/idwr-nested-triplane)

(export ascent-workflow-planner-prewrite-tx-admission-and-savepoint-confinement-test)

(def (%read-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc))))))))

(def (%count-lines path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (if (eof-object? (read-line p)) n (lp (fx+ n 1)))))))

(def (%list-ss-recursive dir)
  (if (not (file-exists? dir))
    '()
    (let lp ((entries (directory-files dir)) (acc '()))
      (if (null? entries)
        acc
        (let* ((name (car entries))
               (full (string-append dir "/" name)))
          (cond
           ((eq? (file-info-type (file-info full #f)) 'directory)
            (lp (cdr entries) (append (%list-ss-recursive full) acc)))
           ((string-suffix? ".ss" name)
            (lp (cdr entries) (cons full acc)))
           (else
            (lp (cdr entries) acc))))))))

(def (%rm-rf! path)
  (when (with-catch (lambda (_) #f) (lambda () (file-info path #f)))
    (if (eq? (file-info-type (file-info path #f)) 'directory)
      (begin
        (for-each (lambda (e) (%rm-rf! (string-append path "/" e)))
                  (directory-files path))
        (delete-directory path))
      (delete-file path))))

(def (%throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def ascent-workflow-planner-prewrite-tx-admission-and-savepoint-confinement-test
  (test-suite "ADR-0176 Ascent workflow planner, pre-write tx admission, savepoint confinement & TCP/fan-out hardening"

    (test-case "REQ-JPROTO-86: Pure-Scheme Ascent workflow-DAG schedule verifier & stratified ready/blocked frontier"
      ;; 1. Acyclic diamond DAG: t1, t2 depend on t0; t3 depends on t1 & t2
      (let ((ids '("t0" "t1" "t2" "t3"))
            (edges '(("t1" . "t0") ("t2" . "t0") ("t3" . "t1") ("t3" . "t2"))))
        (let-values (((ok? rep) (ascent-verify-workflow-schedule ids edges edges '("t0" "t1" "t2" "t3"))))
          (check ok? => #t)
          (check (cdr (assq 'ascent-engine rep)) => "gerbil-ascent-semi-naive")
          (check (cdr (assq 'was-cyclic rep)) => #f)
          (check (cdr (assq 'post-cycle-nodes rep)) => '())
          (check (cdr (assq 'order-violations rep)) => '())
          (check (cdr (assq 'missing-tasks rep)) => '()))
        ;; Reversed order MUST fail closed with order-violations
        (let-values (((ok? rep) (ascent-verify-workflow-schedule ids edges edges '("t3" "t1" "t2" "t0"))))
          (check ok? => #f)
          (check (pair? (cdr (assq 'order-violations rep))) => #t))
        ;; Missing task MUST fail closed
        (let-values (((ok? rep) (ascent-verify-workflow-schedule ids edges edges '("t0" "t1" "t2"))))
          (check ok? => #f)
          (check (member "t3" (cdr (assq 'missing-tasks rep))) ? pair?))
        ;; Duplicate scheduled task MUST fail closed
        (let-values (((ok? rep) (ascent-verify-workflow-schedule ids edges edges '("t0" "t0" "t1" "t2" "t3"))))
          (check ok? => #f)
          (check (cdr (assq 'error rep)) => 'duplicate-scheduled-task))
        ;; Cross-tenant isolation: t1 (tenant 20) depends on t0 (tenant 10)
        (let ((tenants '(("t0" . 10) ("t1" . 20) ("t2" . 10) ("t3" . 20))))
          (let-values (((ok? rep) (ascent-verify-workflow-schedule
                                    ids edges edges '("t0" "t1" "t2" "t3") tenants: tenants)))
            (check ok? => #f)
            (check (pair? (cdr (assq 'tenant-violations rep))) => #t))
          ;; Transitive delegation 10 -> 15 -> 20 authorizes t1 & t3 to depend on t0/t2!
          (let-values (((ok? rep) (ascent-verify-workflow-schedule
                                    ids edges edges '("t0" "t1" "t2" "t3")
                                    tenants: tenants
                                    delegations: '((10 . 15) (15 . 20)))))
            (check ok? => #t)
            (check (cdr (assq 'tenant-violations rep)) => '())))
        ;; Stratified ready/blocked frontier progression
        (let-values (((ok0 r0) (ascent-workflow-ready-frontier ids edges '() '())))
          (check ok0 => #t)
          (check (cdr (assq 'ready-tasks r0)) => '("t0"))
          (check (cdr (assq 'blocked-tasks r0)) => '()))
        ;; After t0 completes, t1 & t2 become ready; t3 still unmet
        (let-values (((ok1 r1) (ascent-workflow-ready-frontier ids edges '("t0") '())))
          (check ok1 => #t)
          (check (length (cdr (assq 'ready-tasks r1))) => 2)
          (check (member "t1" (cdr (assq 'ready-tasks r1))) ? pair?)
          (check (member "t2" (cdr (assq 'ready-tasks r1))) ? pair?)
          (check (cdr (assq 'blocked-tasks r1)) => '()))
        ;; If t1 fails, t3 is transitively blocked while t2 remains ready!
        (let-values (((ok2 r2) (ascent-workflow-ready-frontier ids edges '("t0") '("t1"))))
          (check ok2 => #t)
          (check (cdr (assq 'ready-tasks r2)) => '("t2"))
          (check (cdr (assq 'blocked-tasks r2)) => '("t3"))))

      ;; 2. Live `schedule-epistemic-subgraph` integration (cyclic + acyclic + tenant fail-closed)
      (let* ((cyc-specs
               '(((id . "a") (model . "gemma4") (weight . 3) (deps . ("b")) (prompt . "p-a"))
                 ((id . "b") (model . "gemma4") (weight . 2) (deps . ("a")) (prompt . "p-b"))
                 ((id . "c") (model . "qwen4")  (weight . 4) (deps . ("a")) (prompt . "p-c"))))
             (plan (schedule-epistemic-subgraph cyc-specs)))
        (check (pair? plan) => #t)
        (check (cdr (assq 'was-cyclic plan)) => #t)
        (check (cdr (assq 'post-break-acyclic plan)) => #t)
        (check (cdr (assq 'ascent-engine plan)) => "gerbil-ascent-semi-naive")
        (check (cdr (assq 'ascent-verified plan)) => #t)
        (check (pair? (cdr (assq 'ascent-pre-cycles plan))) => #t)
        (check (pair? (cdr (assq 'ascent-initial-ready plan))) => #t))

      ;; Cross-tenant dependency in `schedule-epistemic-subgraph` MUST fail closed -> #f
      (let* ((bad-tenant-specs
               '(((id . "t0") (model . "gemma4") (weight . 1) (tenant . 10) (deps . ()) (prompt . "p0"))
                 ((id . "t1") (model . "gemma4") (weight . 1) (tenant . 99) (deps . ("t0")) (prompt . "p1"))))
             (bad-plan (schedule-epistemic-subgraph bad-tenant-specs)))
        (check bad-plan => #f)))

    (test-case "REQ-JPROTO-87: Live pre-write Ascent patch-DAG admission gate & nested co-evolution integration"
      ;; 1. Valid disjoint multi-file candidate -> admitted
      (let-values (((ok? tag _rep)
                    (tx-plan-admit-with-ascent
                      '((id . clean) (files . (("a.c" . "int a=1;") ("sub/b.c" . "int b=2;")))))))
        (check ok? => #t)
        (check tag => 'tx-plan-admitted))
      ;; 2. Duplicate same-path write in plain `files` -> rejected fail-closed by Ascent `write_conflict`
      (let-values (((ok? tag rep)
                    (tx-plan-admit-with-ascent
                      '((id . dup) (files . (("a.c" . "int a=1;") ("a.c" . "int a=2;")))))))
        (check ok? => #f)
        (check tag => 'tx-patch-write-conflict)
        (check (pair? (cdr (assq 'conflicts rep))) => #t))
      ;; 3. Ordered `patch-units` writing same file sequentially -> admitted
      (let-values (((ok? tag _rep)
                    (tx-plan-admit-with-ascent
                      '((id . ordered)
                        (patch-units . (((id . p1) (deps . ()) (files . (("a.c" . "v1"))))
                                        ((id . p2) (deps . (p1)) (files . (("a.c" . "v2"))))))))))
        (check ok? => #t)
        (check tag => 'tx-plan-admitted))
      ;; 4. Cyclic `patch-units` -> rejected fail-closed with `tx-patch-dag-cycle`
      (let-values (((ok? tag rep)
                    (tx-plan-admit-with-ascent
                      '((id . cyc)
                        (patch-units . (((id . p1) (deps . (p2)) (files . (("a.c" . "v1"))))
                                        ((id . p2) (deps . (p1)) (files . (("b.c" . "v2"))))))))))
        (check ok? => #f)
        (check tag => 'tx-patch-dag-cycle)
        (check (pair? (cdr (assq 'cycles rep))) => #t))
      ;; 5. Unsafe path traversal in candidate -> rejected BEFORE disk write
      (let-values (((ok? tag _rep)
                    (tx-plan-admit-with-ascent
                      '((id . esc) (files . (("../outside.c" . "boom")))))))
        (check ok? => #f)
        (check tag => 'tx-unsafe-rel-path))
      ;; 6. End-to-end `run-nested-spec-code-coevo!`: rejects bad first impl BEFORE touching disk, commits clean second impl
      (let ((ws-dir (string-append "/tmp/kont_p103_coevo_" (number->string (##os-getpid)))))
        (%rm-rf! ws-dir)
        (try
          (let* ((eval-eng
                   (.o (:: @ EpistemicEngine.)
                       evaluate: (lambda (_ps _dom _qt cands)
                                   `((probs . ,(let lp ((i 0) (n (length cands)) (acc '()))
                                                 (if (fx>= i n)
                                                   (reverse acc)
                                                   (lp (fx+ i 1) n (cons (- 0.9 (* i 0.1)) acc)))))))))
                 (ok-ver (make-verifier-engine 'always-ok (lambda (_s _c _i _p _pr) (values #t 'clang-ws-clean))))
                 (specs '(((id . s1) (files . (("spec.txt" . "spec-v1"))))))
                 (impl-fn (lambda (_sp)
                            '(((id . bad-conflict)
                               (tags . ())
                               (files . (("impl.c" . "v1") ("impl.c" . "v2"))))
                              ((id . bad-escape)
                               (tags . ())
                               (files . (("../escape.c" . "evil"))))
                              ((id . good-impl)
                               (tags . ())
                               (files . (("impl.c" . "int ok(void){return 0;}")))))))
                 (res (run-nested-spec-code-coevo! ws-dir 42 (s32vector 1) specs impl-fn eval-eng (list ok-ver))))
            (check (cdr (assq 'verified? res)) => #t)
            (check (cdr (assq 'winning-impl-id res)) => 'good-impl)
            (check (cdr (assq 'ascent-tx-rejected res)) => 2)
            (check (cdr (assq 'impl-attempts res)) => 1)
            (check (member 'tx-patch-write-conflict (cdr (assq 'learned-tags res))) ? pair?)
            (check (member 'tx-unsafe-rel-path (cdr (assq 'learned-tags res))) ? pair?)
            (check (file-exists? (string-append ws-dir "/../escape.c")) => #f))
          (finally (%rm-rf! ws-dir)))))

    (test-case "REQ-JPROTO-88: Complete savepoint workspace confinement (symlink/traversal rejection & zero %sp-join)"
      (let* ((base    (string-append "/tmp/kont_p103_sp_" (number->string (##os-getpid))))
             (root    (string-append base "/ws"))
             (outside (string-append base "/outside"))
             (out-f   (string-append outside "/secret.txt")))
        (%rm-rf! base)
        (try
          (create-directory* root)
          (create-directory* outside)
          (call-with-output-file out-f (lambda (p) (display "ORIGINAL" p)))
          (create-symbolic-link outside (string-append root "/symdir"))
          (let ((spws (make-savepoint-workspace root)))
            (check (sp-ws-push! spws) => 1)
            ;; Valid nested write + bit-exact rollback
            (sp-ws-write! spws "nested/ok.c" "int x = 1;")
            (check (file-exists? (string-append root "/nested/ok.c")) => #t)
            ;; Reject absolute path, traversal, NUL, backslash, colon, symlink escape!
            (check (%throws? (lambda () (sp-ws-write! spws "/etc/passwd" "x"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws "../outside/secret.txt" "HACK"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws "nested/../../outside/secret.txt" "HACK"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws "a\\b.c" "x"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws "C:evil.c" "x"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws (string-append "a" (string #\nul) "b") "x"))) => #t)
            (check (%throws? (lambda () (sp-ws-write! spws "symdir/secret.txt" "HACK"))) => #t)
            ;; Outside secret MUST remain bit-exact untouched!
            (check (%read-text out-f) => "ORIGINAL\n")
            ;; Rollback removes nested/ok.c cleanly
            (let ((rb (sp-ws-rollback-top! spws)))
              (check (cdr (assq 'all-exact? rb)) => #t)
              (check (file-exists? (string-append root "/nested/ok.c")) => #f)))
          ;; Source-level proof: `%sp-join` completely excised from `idwr-nested-triplane.ss`
          (check (rc-string-contains? (%read-text "server/actor-protocol/idwr-nested-triplane.ss") "%sp-join") => #f)
          (finally (%rm-rf! base)))))

    (test-case "REQ-JPROTO-89: Bounded TCP fast-rpc frame admission (live 512 MiB header rejection) & fan-out tmp isolation"
      ;; 1. Frame length boundary checks
      (check +idwr-tcp-max-frame-bytes+ => 1048576)
      (check (idwr-tcp-frame-length-valid? 0) => #f)
      (check (idwr-tcp-frame-length-valid? -1) => #f)
      (check (idwr-tcp-frame-length-valid? 1) => #t)
      (check (idwr-tcp-frame-length-valid? +idwr-tcp-max-frame-bytes+) => #t)
      (check (idwr-tcp-frame-length-valid? (fx+ +idwr-tcp-max-frame-bytes+ 1)) => #f)
      (check (idwr-tcp-frame-length-valid? #x3fffffff) => #f)
      (check (idwr-tcp-frame-length-valid? 128 64) => #f)
      (check (idwr-tcp-frame-length-valid? 64 64) => #t)

      ;; 2. Live loopback TCP bridge red-team test: send forged 512 MiB header -> dropped pre-alloc,
      ;;    then immediately send valid `fast-rpc` frame -> served cleanly!
      (let* ((port  (fx+ 29100 (modulo (##os-getpid) 800)))
             (calls (box 0))
             (br    (spawn-idwr-tcp-bridge!
                      port
                      (lambda (dec)
                        (set-box! calls (fx+ (unbox calls) 1))
                        (encode-fast-rpc-idwr-decide
                          "tcp-ok" 42 7 2 1 950 0 (cdr (assq 'seqno dec)) +frpc-flag-reply+)))))
        (try
          (thread-sleep! 0.05)
          ;; Attack 1: forged 512 MiB (#x20000000) header -> MUST be rejected without OOM or invoking handler
          (let ((evil (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
            (try
              (write-subu8vector (u8vector #x20 #x00 #x00 #x00) 0 4 evil)
              (force-output evil)
              (let ((got (read-u8 evil)))
                (check (eof-object? got) => #t))
              (finally (with-catch void (lambda () (close-port evil))))))
          ;; Attack 2: zero-length (#x00000000) header -> MUST be rejected without invoking handler
          (let ((zconn (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
            (try
              (write-subu8vector (u8vector #x00 #x00 #x00 #x00) 0 4 zconn)
              (force-output zconn)
              (let ((got (read-u8 zconn)))
                (check (eof-object? got) => #t))
              (finally (with-catch void (lambda () (close-port zconn))))))
          (check (unbox calls) => 0)
          ;; Legitimate framed RPC on the SAME live bridge -> succeeds!
          (let* ((req (encode-fast-rpc-idwr-decide "tcp-req" 42 7 2 0 0 0 77 +frpc-flag-req+))
                 (rep (idwr-tcp-exchange-frame port req)))
            (check (unbox calls) => 1)
            (check (cdr (assq 'chosen-slot rep)) => 1)
            (check (cdr (assq 'seqno rep)) => 77))
          (finally (stop-idwr-tcp-bridge! br))))

      ;; 3. Parallel Actor-Fanout `make-clang-syntax-verifier-engine` with identical `ci = 0` across 4 threads (zero tmp collision!)
      (let* ((v (make-clang-syntax-verifier-engine
                  'p103-clang
                  (lambda (_ci prov)
                    (if (eq? prov 'good)
                      "int ok_fn(int x) { return x + 1; }\n"
                      "int bad_fn(void) { return undeclared_sym; }\n"))))
             (ths (list
                    (spawn (lambda () (let-values (((ok? n) (.call v verify-candidate #f 0 '() 'good))) (cons ok? n))))
                    (spawn (lambda () (let-values (((ok? n) (.call v verify-candidate #f 0 '() 'bad)))  (cons ok? n))))
                    (spawn (lambda () (let-values (((ok? n) (.call v verify-candidate #f 0 '() 'good))) (cons ok? n))))
                    (spawn (lambda () (let-values (((ok? n) (.call v verify-candidate #f 0 '() 'bad)))  (cons ok? n))))))
             (res (map thread-join! ths)))
        (check (car (list-ref res 0)) => #t)
        (check (car (list-ref res 1)) => #f)
        (check (car (list-ref res 2)) => #t)
        (check (car (list-ref res 3)) => #f)))

    (test-case "REQ-JPROTO-90: Upstream zero-alloc closure & repo-wide hygiene gate"
      (let* ((plas-txt (%read-text "server/http-plane/features/cluster-gateway/plas-policy-evolution.ss"))
             (wf-txt   (%read-text "runtime/residency/features/ascent-policy-cone/workflow-planner.ss"))
             (b-loc    (%count-lines "build.ss"))
             (max-res  (apply max (map %count-lines (%list-ss-recursive "runtime/residency"))))
             (max-srv  (apply max (map %count-lines (%list-ss-recursive "server")))))
        (check (rc-string-contains? plas-txt "(string=? (substring") => #f)
        (check (rc-string-contains? wf-txt "csrc/ffi") => #f)
        (check (fx<= b-loc 60) => #t)
        (check (fx< max-res 800) => #t)
        (check (fx< max-srv 800) => #t)
        (displayln "ADR-0176-GATE | pure_ascent_wf=#t | prewrite_tx=#t | sp_confined=#t | tcp_max="
                   +idwr-tcp-max-frame-bytes+
                   " | build_ss_loc=" b-loc
                   " | max_res=" max-res
                   " | max_srv=" max-srv)))))
