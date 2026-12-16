;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test for Constitutional Law 25:
;;; Multi-Stratum Virtual `EMUU-KV` Compositional Stitching, Shared-Root Prefix
;;; Reuse, Cross-Stratum `Super32` Multi-Anchor Protection, & Transitive `DRed`
;;; Composed-Cone Invalidation (`CS-1a..1e`, `[RED-NEG-CS-1..7]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-closure)

(export multi-stratum-composition-pbt-test)

(def (mk-spec id rank len off)
  (make-stratum-composition-spec id rank len off))

(def (mk-cone-id cid cids sha
                 (epoch 1) (tenant "t1") (has-gdn? #t) (rec 48))
  (make-composed-cone-identity
    cid "md-openjev" 12345 "f16" tenant epoch cids sha has-gdn? rec))

(def multi-stratum-composition-pbt-test
  (test-suite "Constitutional Law 25 — Multi-Stratum Virtual EMUU-KV Composition"

    (test-case "CS-1a: C4 canonicalization deduplicates, sorts strictly, filters defeated, preserves bare single-stratum key"
      (let* ((s3 (mk-spec "optical-2m"   30 320 2263812))
             (s1 (mk-spec "reactor-0m"   10 300 0))
             (s2 (mk-spec "injector-1m"  20 310 1131900))
             (dup-s1 (mk-spec "reactor-0m" 10 300 0))
             (canon (multi-stratum-canonicalize-strata
                      MultiStratumCompositionPolicy.
                      (list s3 dup-s1 s2 s1) '())))
        (check (map stratum-composition-spec-stratum-id canon)
               => '("reactor-0m" "injector-1m" "optical-2m"))
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. canon) => #t)
        (check (multi-stratum-cone-id-for-ids MultiStratumCompositionPolicy. '("reactor-0m"))
               => "reactor-0m")
        (check (multi-stratum-cone-id-for-ids
                 MultiStratumCompositionPolicy. '("reactor-0m" "injector-1m" "optical-2m"))
               => "cone:reactor-0m+injector-1m+optical-2m")
        ;; Defeating 1.13M filters it cleanly out of canonical cone!
        (let ((surv (multi-stratum-canonicalize-strata
                      MultiStratumCompositionPolicy.
                      (list s3 s1 s2) '("injector-1m"))))
          (check (map stratum-composition-spec-stratum-id surv)
                 => '("reactor-0m" "optical-2m"))
          (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. surv) => #t))))

    (test-case "CS-1b & CS-1c: Exact composed pool hit (0 fg-disk, 0 delta) + Shared-prefix stitch (0 RoPE/GDN err) + Cross-stratum Super32 anchors"
      (let* ((s1 (mk-spec "reactor-0m"  10 100 0))
             (s2 (mk-spec "injector-1m" 20 120 1131900))
             (s3 (mk-spec "optical-2m"  30 140 2263812))
             (ord (list s1 s2 s3))
             (cids '("reactor-0m" "injector-1m" "optical-2m"))
             (cid "cone:reactor-0m+injector-1m+optical-2m")
             (exp (mk-cone-id cid cids "sha-all-3"))
             ;; Exact pool hit
             (p-exact (multi-stratum-evaluate-stitch-plan
                        MultiStratumCompositionPolicy.
                        ord exp 24 '() exp #t 55000000 #f 0 0 #f #f #t #t)))
        (check (multi-stratum-stitch-plan-strategy p-exact) => 'exact-composed-direct-1cb)
        (check (multi-stratum-stitch-plan-prefix-tokens-reused p-exact) => 384)
        (check (multi-stratum-stitch-plan-delta-prefill-tokens p-exact) => 0)
        (check (multi-stratum-stitch-plan-fg-disk-read-bytes p-exact) => 0)
        (check (multi-stratum-stitch-plan-extra-private-gpu-bytes p-exact) => 0)
        (check (multi-stratum-stitch-plan-rope-phase-error p-exact) => 0)
        (check (multi-stratum-stitch-plan-gdn-splice-error p-exact) => 0)
        (check (multi-stratum-stitch-plan-pf1c-invalidated? p-exact) => #t)
        (check (multi-stratum-stitch-plan-pinned-stratum-anchors p-exact) => 3)
        ;; Every Super32 block covering tokens [24..384) = blocks 0..11 must be pinned!
        (check (multi-stratum-stitch-plan-anchor-blocks p-exact)
               => '(0 1 2 3 4 5 6 7 8 9 10 11))
        ;; Shared-prefix stitch reusing S1 (124 tokens = 24 spine + 100 S1)
        (let* ((pfx-id (mk-cone-id "reactor-0m" '("reactor-0m") "sha-s1"))
               (p-stitch (multi-stratum-evaluate-stitch-plan
                           MultiStratumCompositionPolicy.
                           ord exp 24 '() #f #f 0 pfx-id 124 22000000 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p-stitch) => 'shared-prefix-plus-delta-suffix)
          (check (multi-stratum-stitch-plan-prefix-cone-id p-stitch) => "reactor-0m")
          (check (multi-stratum-stitch-plan-prefix-ids p-stitch) => '("reactor-0m"))
          (check (multi-stratum-stitch-plan-suffix-ids p-stitch) => '("injector-1m" "optical-2m"))
          (check (multi-stratum-stitch-plan-prefix-tokens-reused p-stitch) => 124)
          (check (multi-stratum-stitch-plan-delta-prefill-tokens p-stitch) => 260)
          (check (+ (multi-stratum-stitch-plan-prefix-tokens-reused p-stitch)
                    (multi-stratum-stitch-plan-delta-prefill-tokens p-stitch)) => 384)
          (check (multi-stratum-stitch-plan-rope-phase-error p-stitch) => 0)
          (check (multi-stratum-stitch-plan-gdn-splice-error p-stitch) => 0)
          (check (multi-stratum-stitch-plan-pinned-stratum-anchors p-stitch) => 3))))

    (test-case "RED-NEG-CS-1..6: All 6 constructive policy red-team attacks fail closed"
      (let* ((s1 (mk-spec "reactor-0m"  10 100 0))
             (s2 (mk-spec "injector-1m" 20 120 1131900))
             (ord (list s1 s2))
             (cids '("reactor-0m" "injector-1m"))
             (cid "cone:reactor-0m+injector-1m")
             (exp (mk-cone-id cid cids "sha-12")))
        ;; RED-NEG-CS-1: naive RoPE-unaligned blind raw KV concat rejected!
        (let ((p1 (multi-stratum-evaluate-stitch-plan
                    MultiStratumCompositionPolicy. ord exp 24 '() #f #f 0 #f 0 0 #t #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p1) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-reason p1) => 'reject-naive-rope-raw-kv-concat-forbidden))
        ;; RED-NEG-CS-2: raw GDN state splice without delta recurrence rejected!
        (let ((p2 (multi-stratum-evaluate-stitch-plan
                    MultiStratumCompositionPolicy. ord exp 24 '() #f #f 0 #f 0 0 #f #t #t #t)))
          (check (multi-stratum-stitch-plan-strategy p2) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-reason p2) => 'reject-raw-gdn-state-splice-forbidden))
        ;; RED-NEG-CS-3: defeated constituent stratum rejected as zombie!
        (let ((p3 (multi-stratum-evaluate-stitch-plan
                    MultiStratumCompositionPolicy. ord exp 24 '("injector-1m") exp #t 0 #f 0 0 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p3) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-reason p3) => 'reject-defeated-constituent-stratum))
        ;; RED-NEG-CS-4: stale epoch or foreign tenant cached cone rejected!
        (let* ((stale-hit   (mk-cone-id cid cids "sha-12" 99 "t1" #t 48))
               (foreign-hit (mk-cone-id cid cids "sha-12" 1 "foreign" #t 48))
               (p4a (multi-stratum-evaluate-stitch-plan
                      MultiStratumCompositionPolicy. ord exp 24 '() stale-hit #t 0 #f 0 0 #f #f #t #t))
               (p4b (multi-stratum-evaluate-stitch-plan
                      MultiStratumCompositionPolicy. ord exp 24 '() foreign-hit #t 0 #f 0 0 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p4a) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-strategy p4b) => 'reject-fail-closed))
        ;; RED-NEG-CS-5: unpinned cross-stratum Super32 anchor rejected!
        (let ((p5 (multi-stratum-evaluate-stitch-plan
                    MultiStratumCompositionPolicy. ord exp 24 '() exp #t 0 #f 0 0 #f #f #f #t)))
          (check (multi-stratum-stitch-plan-strategy p5) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-reason p5) => 'reject-unpinned-cross-stratum-super32-anchor))
        ;; RED-NEG-CS-6: non-canonical C4 permutation `[s2, s1]` rejected!
        (let* ((bad-ord (list s2 s1))
               (bad-exp (mk-cone-id "cone:injector-1m+reactor-0m" '("injector-1m" "reactor-0m") "sha-21"))
               (p6 (multi-stratum-evaluate-stitch-plan
                     MultiStratumCompositionPolicy. bad-ord bad-exp 24 '() #f #f 0 #f 0 0 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p6) => 'reject-fail-closed)
          (check (multi-stratum-stitch-plan-reason p6) => 'reject-noncanonical-c4-permutation))))

    (test-case "CS-1d: Transitive DRed defeat purges ALL containing composed cones while preserving disjoint cones"
      (let ((alist '(("cone:reactor-0m+injector-1m+optical-2m" "reactor-0m" "injector-1m" "optical-2m")
                     ("cone:reactor-0m+injector-1m" "reactor-0m" "injector-1m")
                     ("cone:reactor-0m+optical-2m" "reactor-0m" "optical-2m")
                     ("optical-2m" "optical-2m"))))
        (let-values (((evict keep)
                      (multi-stratum-transitive-defeat-ids
                        MultiStratumCompositionPolicy. "injector-1m" alist)))
          (check evict => '("cone:reactor-0m+injector-1m+optical-2m"
                            "cone:reactor-0m+injector-1m"))
          (check keep  => '("cone:reactor-0m+optical-2m"
                            "optical-2m")))))

    (test-case "POO/CLOS-MOP inheritance, slot-dependency trace, and Pipeline prototype wiring"
      (let ((deps (multi-stratum-policy-slot-dependencies MultiStratumCompositionPolicy.)))
        (check (pair? deps) => #t)
        (check (and (memq 'forbid-naive-raw-kv-concat? deps) #t) => #t)
        (check (and (memq 'pin-all-stratum-super32-anchors? deps) #t) => #t)
        (check (and (memq 'max-fanout-k deps) #t) => #t))
      (check (.@ EpistemicMultiStratumCompositionPipeline. shared-prefix-delta-stitch?) => #t)
      (check (.@ EpistemicMultiStratumCompositionPipeline. zero-rope-phase-error?) => #t)
      (check (.@ EpistemicMultiStratumCompositionPipeline. zero-gdn-splice-error?) => #t)
      (check (.@ EpistemicMultiStratumCompositionPipeline. cross-stratum-super32-pinning?) => #t)
      (check (.@ EpistemicMultiStratumCompositionPipeline. transitive-dred-invalidation?) => #t)
      (check (procedure? (.@ EpistemicMultiStratumCompositionPipeline. .compose-query!)) => #t)
      (check (multi-stratum-worker-fault-count) => 0))))
