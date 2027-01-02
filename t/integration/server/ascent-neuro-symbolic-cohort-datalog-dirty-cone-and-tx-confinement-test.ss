;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 102 (ADR-0173, REQ-JPROTO-81..85) Live Integration & Red-Team Suite:
;;;   1. Live `:gerbil-ascent` Semi-Naive Datalog policy dirty-cone oracle
;;;      (`ascent-compute-policy-dirty-cone`, `ascent-verify-dirty-cone-parity`):
;;;      sequential chain, fork, diamond merge, transitive tenant delegation,
;;;      stratified cross-tenant leak (`403`), cycle detection (`422`), CSR
;;;      divergence rejection (`422`), and live dual-engine parity inside
;;;      `compute-policy-swap-dirty-cone` (`PolicyBoundTimelineProto.`).
;;;   2. Live Actor-Fanout concurrent stress on mutex-guarded `cdcl-store-learn!`
;;;      across 8 parallel threads (256 distinct tags, 0 lost updates) + live
;;;      `AscentPrunerEngine.` / `AscentCdclCriticEngine.` multi-hop pruning.
;;;   3. Live `ascent-compile-memtree-guards` fail-closed bounds validation and
;;;      live `ascent-verify-tx-dag-conflicts` cycle + multi-writer detection.
;;;   4. Live `tx-workspace-write!` / `tx-workspace-resolve-path` red-team
;;;      path-traversal and symlink-escape rejection + atomic FNV-64 rollback.
;;;   5. Structural cohort gate (`ADR-0173-GATE`): 7 promoted Ascent IDWR
;;;      modules + `ascent-policy-cone`, `build_ss_loc <= 60`, `bare_sc = 0`,
;;;      `max_res < 800`, `max_srv < 800`, pure-Scheme actuator boundary PASS.

(import :std/test
        (only-in :clan/poo/object .call .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/cone
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/types
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/interface
                   (Feature AscentPolicyConeFeature))
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx
        :tao3k/kontinuum/dev/check-actuator-boundary)

(export ascent-neuro-symbolic-cohort-datalog-dirty-cone-and-tx-confinement-test)

(def (%read-all-lines path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))))

(def (%read-all-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc))))))))

(def (%walk-ss dir)
  (let ((out '()))
    (let walk ((d dir))
      (when (file-exists? d)
        (for-each
          (lambda (name)
            (let ((full (string-append d "/" name)))
              (cond
                ((eq? (file-type full) 'directory) (walk full))
                ((string-suffix? ".ss" name) (set! out (cons full out))))))
          (directory-files d))))
    out))

(def (%count-bare-sc dirs)
  (let ((hits 0))
    (for-each
      (lambda (d)
        (for-each
          (lambda (f)
            (for-each
              (lambda (ln)
                (let* ((semi (rc-string-contains-at ln ";" 0))
                       (code (if semi (substring ln 0 semi) ln)))
                  (when (or (rc-string-contains? code "(string-contains ")
                            (rc-string-contains? code "(string-contains-ci "))
                    (set! hits (fx+ hits 1)))))
              (%read-all-lines f)))
          (%walk-ss d)))
      dirs)
    hits))

(def (%max-loc dir)
  (let ((mx 0))
    (for-each
      (lambda (f)
        (let ((n (length (%read-all-lines f))))
          (when (fx> n mx) (set! mx n))))
      (%walk-ss dir))
    mx))

(def (%raises? thunk)
  (with-catch (lambda (_) #t) (lambda () (thunk) #f)))

(def (%rm-rf-safe dir)
  (when (file-exists? dir)
    (let walk ((p dir))
      (let ((ft (with-catch (lambda (_) #f) (lambda () (file-info-type (file-info p #f))))))
        (cond
          ((eq? ft 'symbolic-link) (with-catch void (lambda () (delete-file p))))
          ((eq? ft 'directory)
           (for-each (lambda (n) (walk (string-append p "/" n))) (directory-files p))
           (with-catch void (lambda () (delete-directory p))))
          (ft (with-catch void (lambda () (delete-file p)))))))))

(def ascent-neuro-symbolic-cohort-datalog-dirty-cone-and-tx-confinement-test
  (test-suite "ADR-0173 Ascent neuro-symbolic cohort, Datalog dirty-cone and tx confinement"

    (test-case "REQ-JPROTO-83: live Ascent Semi-Naive Datalog dirty-cone handles diamond, delegation, leak, cycle & CSR divergence"
      (let ((nodes '("s0:0" "s0:1" "s1:1" "m:2" "t2:0" "t2:1"))
            (edges '(("s0:0" . "s0:1")
                     ("s0:0" . "s1:1")
                     ("s0:1" . "m:2")
                     ("s1:1" . "m:2")
                     ("t2:0" . "t2:1")))
            (doms  '(("s0:0" . 101) ("s0:1" . 101) ("s1:1" . 101) ("m:2" . 101)
                     ("t2:0" . 202) ("t2:1" . 202))))
        ;; 1. Clean diamond propagation isolated to tenant 101
        (let-values (((ok? code rep)
                      (ascent-compute-policy-dirty-cone nodes edges '("s0:0") doms domain-tag: 101)))
          (check ok? => #t)
          (check code => 200)
          (check (hash-get rep "engine") => "gerbil-ascent-semi-naive")
          (check (hash-get rep "acyclic") => #t)
          (check (hash-get rep "tenant_isolated") => #t)
          (check (hash-get rep "dirty_cone_nodes") => '("m:2" "s0:0" "s0:1" "s1:1"))
          (check (hash-get rep "clean_nodes") => '("t2:0" "t2:1")))
        ;; 2. Cross-tenant edge triggers stratified `tenant_leak` -> 403 fail-closed!
        (let-values (((ok? code rep)
                      (ascent-compute-policy-dirty-cone
                        nodes (cons '("s0:1" . "t2:0") edges) '("s0:0") doms domain-tag: 101)))
          (check ok? => #f)
          (check code => 403)
          (check (hash-get rep "error") => "ascent-cross-tenant-dirty-cone-leak")
          (check (hash-get rep "tenant_isolated") => #f)
          (check (hash-get rep "tenant_leak_nodes") => '("t2:0" "t2:1")))
        ;; 3. Explicit delegation `(202 . 101)` authorizes tenant 101 to read 202's delegated branch
        (let-values (((ok? code rep)
                      (ascent-compute-policy-dirty-cone
                        nodes (cons '("s0:1" . "t2:0") edges) '("s0:0") doms
                        domain-tag: 101 delegations: '((202 . 101)))))
          (check ok? => #t)
          (check code => 200)
          (check (hash-get rep "tenant_isolated") => #t))
        ;; 4. Dependency cycle triggers `cycle_node` -> 422 fail-closed!
        (let-values (((ok? code rep)
                      (ascent-compute-policy-dirty-cone
                        nodes (cons '("m:2" . "s0:0") edges) '("s0:0") doms domain-tag: 101)))
          (check ok? => #f)
          (check code => 422)
          (check (hash-get rep "error") => "ascent-cyclic-policy-dag")
          (check (hash-get rep "acyclic") => #f))
        ;; 5. Dual-engine CSR divergence fails closed with 422
        (let-values (((ok? code rep)
                      (ascent-verify-dirty-cone-parity
                        nodes edges '("s0:0") doms 101 '("s0:0" "s0:1"))))
          (check ok? => #f)
          (check code => 422)
          (check (hash-get rep "error") => "ascent-csr-dirty-cone-divergence"))
        ;; 6. Malformed domain-tag rejected fail-closed with 400
        (let-values (((ok? code _rep)
                      (ascent-compute-policy-dirty-cone nodes edges '("s0:0") doms domain-tag: 101.0)))
          (check ok? => #f)
          (check code => 400))))

    (test-case "REQ-JPROTO-83: live PolicyBoundTimelineProto compute-policy-swap-dirty-cone certifies Ascent parity"
      (let* ((cp (make-delta-strata-control-plane))
             (tl (make-policy-bound-timeline)))
        (.call tl .record-turn! "sess-a" 16 "m0" 101 cp)
        (.call tl .record-turn! "sess-a" 32 "m0" 101 cp)
        (.call tl .fork-branch! "sess-a" 1 "sess-a-fork" 101)
        (.call tl .record-turn! "sess-a-fork" 48 "m0" 101 cp)
        (.call tl .record-turn! "sess-b" 16 "m0" 202 cp)
        (let* ((h-a  (.call tl .session-history "sess-a"))
               (ps-a (hash-get (car h-a) "policy_seal")))
          (let-values (((ok? code rep)
                        (compute-policy-swap-dirty-cone tl old-policy-seal: ps-a domain-tag: 101)))
            (check ok? => #t)
            (check code => 200)
            (check (hash-get rep "ascent_engine") => "gerbil-ascent-semi-naive")
            (check (hash-get rep "ascent_verified") => #t)
            (check (hash-get rep "tenant_isolated") => #t)
            (check (hash-get rep "dirty_count") => 4)
            (check (hash-get rep "clean_count") => 1)))))

    (test-case "REQ-JPROTO-82: Actor-Fanout concurrent CDCL clause store conserves all 256 tags + Ascent pruner & memtree guard bounds"
      (let* ((store (make-cdcl-clause-store '(seed-conflict seed-conflict)))
             (n-threads 8)
             (per-thread 32)
             (threads
               (let lp ((ti 0) (acc '()))
                 (if (fx>= ti n-threads)
                   acc
                   (lp (fx+ ti 1)
                       (cons (spawn
                               (lambda ()
                                 (do ((j 0 (fx+ j 1))) ((fx= j per-thread))
                                   (cdcl-store-learn!
                                     store
                                     (string->symbol
                                       (string-append "t" (number->string ti) "-c" (number->string j)))))))
                             acc))))))
        (for-each thread-join! threads)
        ;; 1 deduplicated seed + 8*32 = 257 exact tags, ZERO lost updates!
        (check (cdcl-store-count store) => 257)
        ;; Live AscentPrunerEngine + AscentCdclCriticEngine multi-hop transitive pruning
        (let* ((cstore (make-cdcl-clause-store))
               (pruner (make-ascent-pruner-engine
                         'test-pruner
                         (lambda (ci _prov _ctx)
                           (cond ((fx= ci 0) '(uses-raw-ptr))
                                 ((fx= ci 1) '(uses-unsafe-cast))
                                 (else '(pure-scheme))))
                         implications: '((uses-raw-ptr . mem-unsafe)
                                         (uses-unsafe-cast . type-unsafe))
                         forbidden-tags: '(mem-unsafe)
                         clause-store: cstore))
               (critic (make-ascent-cdcl-critic-engine 'test-critic cstore))
               (pvec   (vector 'p0 'p1 'p2)))
          (let-values (((surv1 _elog1) (.call pruner prune-candidates '(0 1 2) pvec #f)))
            (check surv1 => '(1 2)))
          (.call critic critique #f 1 '((verifier . type-unsafe)) 'p1)
          (let-values (((surv2 _elog2) (.call pruner prune-candidates '(0 1 2) pvec #f)))
            (check surv2 => '(2))))
        ;; Live `ascent-compile-memtree-guards` valid multi-hop DRed + fail-closed bounds
        (let-values (((g tcnt auths)
                      (ascent-compile-memtree-guards
                        (u32vector 10 20 30 0)
                        '(0)
                        '((1 . 0) (2 . 1))
                        '((20 . 10))
                        10)))
          (check tcnt => 3)
          (check (u32vector-ref g 1) => 0) ;; node 0 retracted
          (check (u32vector-ref g 3) => 0) ;; node 1 transitively tainted
          (check (u32vector-ref g 5) => 0) ;; node 2 transitively tainted
          (check (u32vector-ref g 7) => 1) ;; node 3 alive
          (check (u32vector-ref g 2) => 10) ;; dom 20 delegated -> 10
          (check (and (member 20 auths) #t) => #t))
        ;; Fail-closed invalid inputs
        (check (%raises? (lambda () (ascent-compile-memtree-guards (u32vector 10 20) '() '() '() -1))) => #t)
        (check (%raises? (lambda () (ascent-compile-memtree-guards (u32vector 10 20) '() '() '() 4294967296))) => #t)
        (check (%raises? (lambda () (ascent-compile-memtree-guards (u32vector 10 20) '(2) '() '() 10))) => #t)
        (check (%raises? (lambda () (ascent-compile-memtree-guards (u32vector 10 20) '() '((0 . 5)) '() 10))) => #t)
        (check (%raises? (lambda () (ascent-compile-memtree-guards (u32vector 10 20) '() '() '((-5 . 10)) 10))) => #t)))

    (test-case "REQ-JPROTO-83: live Ascent transactional patch-DAG conflict & cycle verifier"
      ;; Ordered chain writing same file is conflict-free
      (let-values (((ok? cycs cfgs)
                    (ascent-verify-tx-dag-conflicts
                      '((p1 . p2))
                      '((p1 . "a.ss") (p2 . "a.ss") (p2 . "b.ss")))))
        (check ok? => #t)
        (check cycs => '())
        (check cfgs => '()))
      ;; Unordered concurrent writers to same path detected as write conflict
      (let-values (((ok? cycs cfgs)
                    (ascent-verify-tx-dag-conflicts
                      '()
                      '((p1 . "shared.ss") (p2 . "shared.ss")))))
        (check ok? => #f)
        (check cycs => '())
        (check (fx= (length cfgs) 1) => #t))
      ;; Cyclic patch dependency detected
      (let-values (((ok? cycs _cfgs)
                    (ascent-verify-tx-dag-conflicts
                      '((p1 . p2) (p2 . p3) (p3 . p1))
                      '((p1 . "x.ss") (p2 . "y.ss") (p3 . "z.ss")))))
        (check ok? => #f)
        (check (fx= (length cycs) 3) => #t)))

    (test-case "REQ-JPROTO-84: fail-closed root-confined tx-workspace rejects traversal & symlink escapes and rolls back bit-exact"
      (let* ((base (string-append "/tmp/kont_p102_tx_" (number->string (##os-getpid))))
             (root (string-append base "/ws"))
             (outside (string-append base "/outside.txt"))
             (sym-in-ws (string-append root "/link-out")))
        (%rm-rf-safe base)
        (try
          (create-directory* root)
          (call-with-output-file (list path: outside truncate: #t)
            (lambda (p) (display "DO-NOT-TOUCH" p)))
          (create-symbolic-link outside sym-in-ws)
          (let ((ws (make-tx-workspace root)))
            ;; Safe predicate red-team matrix
            (check (tx-workspace-safe-rel-path? "sub/file.ss") => #t)
            (check (tx-workspace-safe-rel-path? "") => #f)
            (check (tx-workspace-safe-rel-path? "/etc/passwd") => #f)
            (check (tx-workspace-safe-rel-path? "../outside.txt") => #f)
            (check (tx-workspace-safe-rel-path? "a/../../outside.txt") => #f)
            (check (tx-workspace-safe-rel-path? "./a.ss") => #f)
            (check (tx-workspace-safe-rel-path? "a//b.ss") => #f)
            (check (tx-workspace-safe-rel-path? "a\\b.ss") => #f)
            (check (tx-workspace-safe-rel-path? "C:foo.ss") => #f)
            (check (tx-workspace-safe-rel-path? (string-append "a" (string #\nul) "b")) => #f)
            ;; Red-team writes MUST raise and leave `outside.txt` untouched!
            (check (%raises? (lambda () (tx-workspace-write! ws "/tmp/evil_abs.txt" "bad"))) => #t)
            (check (%raises? (lambda () (tx-workspace-write! ws "../outside.txt" "pwned"))) => #t)
            (check (%raises? (lambda () (tx-workspace-write! ws "sub/../../outside.txt" "pwned"))) => #t)
            (check (%raises? (lambda () (tx-workspace-write! ws "link-out" "pwned"))) => #t)
            (check (tx-file-fnv64 outside) => (tx-string-fnv64 "DO-NOT-TOUCH"))
            ;; Valid nested write -> FNV-64 verify -> atomic rollback restores cleanly
            (let ((d (tx-workspace-write! ws "nested/ok.ss" "(export ok)")))
              (check d => (tx-file-fnv64 (string-append root "/nested/ok.ss")))
              (let ((rb (tx-workspace-rollback! ws)))
                (check (cdr (assq 'all-exact? rb)) => #t)
                (check (file-exists? (string-append root "/nested/ok.ss")) => #f))))
          (finally (%rm-rf-safe base)))))

    (test-case "REQ-JPROTO-81 & 85: first-class Ascent build cohort and structural invariants gate"
      (let* ((ap-build (%read-all-text "server/actor-protocol/build.ss"))
             (ds-build (%read-all-text "server/http-plane/features/microkernel-gateway/build.ss"))
             (promoted '("idwr-mesh-actor" "idwr-formal-oracles"
                         "idwr-triplane-tx" "idwr-nested-triplane"))
             (converged-rt '("runtime/residency/features/idwr-mesh/engine-mesh.ss"
                             "runtime/residency/features/idwr-mesh/ascent-mesh.ss"
                             "runtime/residency/features/idwr-mesh/actor-amb.ss"))
             (all-promoted? (and (andmap (lambda (m) (rc-string-contains? ap-build (string-append "\"" m "\"")))
                                         promoted)
                                 (andmap file-exists? converged-rt)))
             (init-src (%read-all-text "init.ss"))
             (has-cone? (and (rc-string-contains? init-src "+ascent-policy-cone")
                             (file-exists? "runtime/residency/features/ascent-policy-cone/cone.ss")
                             (not (file-exists? "server/http-plane/features/microkernel-gateway/ascent-policy-cone.ss"))))
             (build-loc (length (%read-all-lines "build.ss")))
             (bare-sc   (%count-bare-sc '("compiler" "profiles" "runtime" "server")))
             (max-res   (%max-loc "runtime/residency"))
             (max-srv   (%max-loc "server")))
        (assert-pure-scheme-control-plane-boundary! ".")
        (check all-promoted? => #t)
        (check has-cone? => #t)
        (check (fx<= build-loc 60) => #t)
        (check bare-sc => 0)
        (check (fx< max-res 800) => #t)
        (check (fx< max-srv 800) => #t)
        ;; Verify `(residency +ascent-policy-cone)` Yuanxu Feature & `:std/interface` contract:
        (let* ((scope ((.@ AscentPolicyConeFeature refine) (.o)))
               (iface (make-ascent-policy-cone-iface)))
          (check (element? ResidencyAscentPolicyConeFeatureContract scope) => #t)
          (check (.@ AscentPolicyConeFeature requires) => '(emmu-kv/dag-sealing))
          (check (AscentPolicyConeIface? iface) => #t)
          (let-values (((ok? code rep)
                        (AscentPolicyConeIface-compute-dirty-cone
                          iface '("n0" "n1") '(("n0" . "n1")) '("n0") '(("n0" . 7) ("n1" . 7)) 7 '())))
            (check ok? => #t)
            (check code => 200)
            (check (hash-get rep "dirty_cone_nodes") => '("n0" "n1"))))
        (displayln "ADR-0173-GATE | promoted_ascent=7 | pure_ascent_cone=#t | bare_sc=" bare-sc
                   " | build_ss_loc=" build-loc " | max_res=" max-res " | max_srv=" max-srv)))))
