;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `epistemic-multi-stratum-composition-policy.ss`
;;; (Constitutional Law 25 — Multi-Stratum Virtual EMUU-KV Composition).

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy)

(export epistemic-multi-stratum-composition-policy-pure-pbt-test)

(def (%mk-cid cone-id cids epoch tenant digest arch dtype sha has-gdn? rbuf)
  (make-composed-cone-identity cone-id digest arch dtype tenant epoch cids sha has-gdn? rbuf))

(def epistemic-multi-stratum-composition-policy-pure-pbt-test
  (test-suite "epistemic-multi-stratum-composition-policy-pure-pbt"

    (test-case "canonicalize-c4-order-dedup-defeat-and-cap"
      (let* ((s-b (make-stratum-composition-spec "s-b" 2 40 100))
             (s-a (make-stratum-composition-spec "s-a" 1 32 0))
             (s-c (make-stratum-composition-spec "s-c" 2 16 200))
             (s-a-dup (make-stratum-composition-spec "s-a" 9 99 999))
             (s-def (make-stratum-composition-spec "s-def" 0 16 0))
             (ord (multi-stratum-canonicalize-strata
                    MultiStratumCompositionPolicy.
                    (list s-c s-b s-def s-a-dup s-a)
                    '("s-def"))))
        (check (map stratum-composition-spec-stratum-id ord) => '("s-a" "s-b" "s-c"))
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. '()) => #t)
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. (list s-a)) => #t)
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. ord) => #t)
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. (list s-b s-a)) => #f)
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. (list s-c s-b)) => #f)
        (check (multi-stratum-is-canonical-c4? MultiStratumCompositionPolicy. (list s-a s-a)) => #f)
        ;; Max strata cap (8)
        (let* ((ten (let lp ((i 10) (acc '()))
                      (if (fx<= i 0) acc
                          (lp (fx- i 1)
                              (cons (make-stratum-composition-spec
                                      (string-append "st-" (number->string i)) i 16 i)
                                    acc)))))
               (capped (multi-stratum-canonicalize-strata MultiStratumCompositionPolicy. ten '())))
          (check (length capped) => +multi-stratum-default-max-cone-strata+)
          (check (stratum-composition-spec-stratum-id (car capped)) => "st-1")
          (check (stratum-composition-spec-stratum-id (car (reverse capped))) => "st-8"))
        ;; Cone ID naming
        (check (multi-stratum-cone-id-for-ids MultiStratumCompositionPolicy. '()) => "cone:empty")
        (check (multi-stratum-cone-id-for-ids MultiStratumCompositionPolicy. '("s-a")) => "s-a")
        (check (multi-stratum-cone-id-for-ids MultiStratumCompositionPolicy. '("s-a" "s-b" "s-c"))
               => "cone:s-a+s-b+s-c")))

    (test-case "super32-spans-exact-blocks-and-zero-len"
      ;; Test positive-length span FIRST so inverted block-loop bound mutants fail fast instead of looping on zero-len spans.
      (let* ((s0 (make-stratum-composition-spec "s0" 0 0 0))
             (s1 (make-stratum-composition-spec "s1" 1 33 0))
             (s2 (make-stratum-composition-spec "s2" 2 31 33)))
        (let-values (((spans-pos blks-pos)
                      (multi-stratum-build-super32-spans
                        MultiStratumCompositionPolicy. 32 (list s1 s2))))
          (check (length spans-pos) => 2)
          (check blks-pos => '(1 2)))
        (let-values (((spans blks)
                      (multi-stratum-build-super32-spans
                        MultiStratumCompositionPolicy. 32 (list s0 s1 s2))))
          (check (length spans) => 3)
          ;; s0: [32,32) -> blocks [1,1)
          (check (composed-stratum-span-start-tok (car spans)) => 32)
          (check (composed-stratum-span-end-tok (car spans)) => 32)
          (check (composed-stratum-span-start-block (car spans)) => 1)
          (check (composed-stratum-span-end-block (car spans)) => 1)
          ;; s1: [32,65) -> blocks [1,3)
          (check (composed-stratum-span-start-block (cadr spans)) => 1)
          (check (composed-stratum-span-end-block (cadr spans)) => 3)
          ;; s2: [65,96) -> blocks [2,3) -> deduplicated union is '(1 2)
          (check (composed-stratum-span-start-block (caddr spans)) => 2)
          (check (composed-stratum-span-end-block (caddr spans)) => 3)
          (check blks => '(1 2)))))

    (test-case "evaluate-stitch-plan-admit-and-fail-closed-branches"
      (let* ((s1 (make-stratum-composition-spec "s1" 1 64 0))
             (s2 (make-stratum-composition-spec "s2" 2 48 64))
             (ord (list s1 s2))
             (rev (list s2 s1))
             (cid "cone:s1+s2")
             (exp-id (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-12" #t 4))
             (exp-nogdn (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-12" #f 0))
             (pfx-id (%mk-cid "s1" '("s1") 7 "t-a" "md-1" 42 "f16" "sha-1" #t 4))
             (bad-tenant (%mk-cid cid '("s1" "s2") 7 "t-b" "md-1" 42 "f16" "sha-12" #t 4))
             (bad-epoch (%mk-cid cid '("s1" "s2") 6 "t-a" "md-1" 42 "f16" "sha-12" #t 4))
             (bad-digest (%mk-cid cid '("s1" "s2") 7 "t-a" "md-2" 42 "f16" "sha-12" #t 4))
             (bad-arch (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 99 "f16" "sha-12" #t 4))
             (bad-dtype (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "bf16" "sha-12" #t 4))
             (bad-sha (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-xx" #t 4))
             (bad-gdn (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-12" #f 4))
             (bad-rbuf (%mk-cid cid '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-12" #t 2))
             (bad-pfx-tenant (%mk-cid "s1" '("s1") 7 "t-b" "md-1" 42 "f16" "sha-1" #t 4))
             (bad-pfx-cids (%mk-cid "s2" '("s2") 7 "t-a" "md-1" 42 "f16" "sha-2" #t 4))
             (bad-exp-cid (%mk-cid "cone:wrong" '("s1" "s2") 7 "t-a" "md-1" 42 "f16" "sha-12" #t 4)))
        ;; 1. Fail-closed rejections
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-id 32 '()
                   #f #f 0 #f 0 0 #t #f #t #t))
               => 'reject-naive-rope-raw-kv-concat-forbidden)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-id 32 '()
                   #f #f 0 #f 0 0 #f #t #t #t))
               => 'reject-raw-gdn-state-splice-forbidden)
        ;; raw-gdn flag ignored when model has no GDN
        (check (multi-stratum-stitch-plan-strategy
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-nogdn 32 '()
                   #f #f 0 #f 0 0 #f #t #t #t))
               => 'cold-full-cone-sequential)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. '() exp-id 32 '()
                   #f #f 0 #f 0 0 #f #f #t #t))
               => 'reject-empty-multi-stratum-cone)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. rev exp-id 32 '()
                   #f #f 0 #f 0 0 #f #f #t #t))
               => 'reject-noncanonical-c4-permutation)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-id 32 '()
                   #f #f 0 #f 0 0 #f #f #f #t))
               => 'reject-unpinned-cross-stratum-super32-anchor)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-id 32 '("s2")
                   #f #f 0 #f 0 0 #f #f #t #t))
               => 'reject-defeated-constituent-stratum)
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord bad-exp-cid 32 '()
                   #f #f 0 #f 0 0 #f #f #t #t))
               => 'reject-cone-identity-mismatch)
        ;; 2. Exact hit from pool (0 FG disk I/O) and from disk (exact-hit-bytes)
        (let ((p-pool (multi-stratum-evaluate-stitch-plan
                        MultiStratumCompositionPolicy. ord exp-id 32 '()
                        exp-id #t 4096 #f 0 0 #f #f #t #t))
              (p-disk (multi-stratum-evaluate-stitch-plan
                        MultiStratumCompositionPolicy. ord exp-id 32 '()
                        exp-id #f 4096 #f 0 0 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p-pool) => 'exact-composed-direct-1cb)
          (check (multi-stratum-stitch-plan-fg-disk-read-bytes p-pool) => 0)
          (check (multi-stratum-stitch-plan-prefix-tokens-reused p-pool) => 144)
          (check (multi-stratum-stitch-plan-delta-prefill-tokens p-pool) => 0)
          (check (multi-stratum-stitch-plan-reason p-pool) => 'exact-composed-pool-hit-zero-fg-io)
          (check (multi-stratum-stitch-plan-strategy p-disk) => 'exact-composed-direct-1cb)
          (check (multi-stratum-stitch-plan-fg-disk-read-bytes p-disk) => 4096)
          (check (multi-stratum-stitch-plan-reason p-disk) => 'exact-composed-disk-hit-direct-1cb))
        ;; 3. Every axis mismatch or unbacked exact hit rejected fail-closed
        (for-each
          (lambda (bad-eh)
            (check (multi-stratum-stitch-plan-reason
                     (multi-stratum-evaluate-stitch-plan
                       MultiStratumCompositionPolicy. ord exp-id 32 '()
                       bad-eh #t 1024 #f 0 0 #f #f #t #t))
                   => 'reject-stale-or-foreign-composed-cone))
          (list bad-tenant bad-epoch bad-digest bad-arch bad-dtype bad-sha bad-gdn bad-rbuf))
        (check (multi-stratum-stitch-plan-reason
                 (multi-stratum-evaluate-stitch-plan
                   MultiStratumCompositionPolicy. ord exp-id 32 '()
                   exp-id #t 1024 #f 0 0 #f #f #t #f))
               => 'reject-stale-or-foreign-composed-cone)
        ;; 4. Shared prefix + delta suffix vs cold fallback
        (let ((p-pfx (multi-stratum-evaluate-stitch-plan
                       MultiStratumCompositionPolicy. ord exp-id 32 '()
                       #f #f 0 pfx-id 96 2048 #f #f #t #t)))
          (check (multi-stratum-stitch-plan-strategy p-pfx) => 'shared-prefix-plus-delta-suffix)
          (check (multi-stratum-stitch-plan-prefix-cone-id p-pfx) => "s1")
          (check (multi-stratum-stitch-plan-prefix-ids p-pfx) => '("s1"))
          (check (multi-stratum-stitch-plan-suffix-ids p-pfx) => '("s2"))
          (check (multi-stratum-stitch-plan-prefix-tokens-reused p-pfx) => 96)
          (check (multi-stratum-stitch-plan-delta-prefill-tokens p-pfx) => 48)
          (check (multi-stratum-stitch-plan-fg-disk-read-bytes p-pfx) => 2048)
          (check (multi-stratum-stitch-plan-rope-phase-error p-pfx) => 0)
          (check (multi-stratum-stitch-plan-gdn-splice-error p-pfx) => 0))
        ;; Incompatible prefix falls back to cold sequential
        (for-each
          (lambda (args)
            (let ((p-cold (multi-stratum-evaluate-stitch-plan
                            MultiStratumCompositionPolicy. ord exp-id 32 '()
                            #f #f 0 (car args) (cadr args) 512 #f #f #t (caddr args))))
              (check (multi-stratum-stitch-plan-strategy p-cold) => 'cold-full-cone-sequential)
              (check (multi-stratum-stitch-plan-prefix-tokens-reused p-cold) => 0)
              (check (multi-stratum-stitch-plan-delta-prefill-tokens p-cold) => 144)))
          (list (list bad-pfx-tenant 96 #t)
                (list bad-pfx-cids 96 #t)
                (list pfx-id 0 #t)
                (list pfx-id 144 #t)
                (list pfx-id 96 #f)))))

    (test-case "transitive-defeat-and-slot-dependencies"
      (let-values (((evict keep)
                    (multi-stratum-transitive-defeat-ids
                      MultiStratumCompositionPolicy.
                      "s2"
                      '(("cone:s1+s2" "s1" "s2")
                        ("cone:s1+s3" "s1" "s3")
                        ("cone:s2+s4" "s2" "s4")))))
        (check evict => '("cone:s1+s2" "cone:s2+s4"))
        (check keep  => '("cone:s1+s3")))
      (let ((deps (multi-stratum-policy-slot-dependencies MultiStratumCompositionPolicy.)))
        (check (pair? deps) => #t)
        (check (fx>= (length deps) 8) => #t)))))
