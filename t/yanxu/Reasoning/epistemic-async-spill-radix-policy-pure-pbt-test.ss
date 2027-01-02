;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for `reasoning/temporal-causality/epistemic-async-spill-radix-policy.ss`.

(import :std/test
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy)

(export epistemic-async-spill-radix-policy-pure-pbt-test)

(.def (NoPromotePolicy. @ AsyncSpillRadixPolicy.)
  promote-non-leaf-parents-ram?: #f)

(.def (RelaxedFencePolicy. @ AsyncSpillRadixPolicy.)
  forbid-gpu-handles-in-worker?: #f
  enforce-atomic-epoch-fence?:   #f
  enforce-atomic-dred-fence?:    #f)

(def (mk-step qid tid cid pcid kind)
  (make-radix-scheduled-step
    kind qid tid (list cid) cid '() pcid "" 32 #f #f #t #f #f))

(def epistemic-async-spill-radix-policy-pure-pbt-test
  (test-suite "epistemic-async-spill-radix-policy-pure-pbt"

    (test-case "identify-non-leaf-parents: steiner roots, intermediate parents, dedup, and opt-out"
      (let* ((s0 (mk-step "q0" "tA" "root-1" #f 'steiner-root-materialize))
             (s1 (mk-step "q1" "tA" "mid-12" "root-1" 'query-execute))
             (s2 (mk-step "q2" "tA" "leaf-12a" "mid-12" 'query-execute))
             (s3 (mk-step "q3" "tA" "leaf-12b" "mid-12" 'query-execute))
             (s4 (mk-step "q4" "tB" "mid-12" "root-b" 'query-execute))
             (s5 (mk-step "q5" "tA" "root-1" #f 'steiner-root-materialize))
             (sched (make-radix-batch-schedule
                      (list s0 s1 s2 s3 s4 s5) 4 2 '("tA" "tB") 100 40 60))
             (res (async-spill-identify-non-leaf-parents AsyncSpillRadixPolicy. sched)))
        (check res => '(("tA" . "root-1") ("tA" . "mid-12") ("tB" . "root-b")))
        (check (async-spill-identify-non-leaf-parents NoPromotePolicy. sched) => '())))

    (test-case "admit-enqueue: gpu-zero, speculative-zero, payload, cap, backpressure, and default cap"
      ;; GPU handle held rejected fail-closed
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 1 0 0 64 256)))
        (check (async-spill-admission-decision-admitted? d) => #f)
        (check (async-spill-admission-decision-needs-drain-first? d) => #f)
        (check (async-spill-admission-decision-reason d) => 'reject-gpu-handle-held)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 0))
      ;; Speculative GPU bytes nonzero rejected
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 16 32 64 256)))
        (check (async-spill-admission-decision-admitted? d) => #f)
        (check (async-spill-admission-decision-reason d) => 'reject-speculative-gpu-nonzero)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 32))
      ;; Empty or negative payload rejected
      (let ((d0 (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 10 0 256))
            (dn (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 10 -5 256)))
        (check (async-spill-admission-decision-reason d0) => 'reject-empty-payload)
        (check (async-spill-admission-decision-reason dn) => 'reject-empty-payload))
      ;; Single job exceeding cap rejected (no drain possible)
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 0 257 256)))
        (check (async-spill-admission-decision-admitted? d) => #f)
        (check (async-spill-admission-decision-needs-drain-first? d) => #f)
        (check (async-spill-admission-decision-reason d) => 'reject-exceeds-host-queue-cap))
      ;; Exact single-job cap boundary admitted
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 0 256 256)))
        (check (async-spill-admission-decision-admitted? d) => #t)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 256))
      ;; Queue sum exceeding cap requests backpressure drain
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 200 57 256)))
        (check (async-spill-admission-decision-admitted? d) => #f)
        (check (async-spill-admission-decision-needs-drain-first? d) => #t)
        (check (async-spill-admission-decision-reason d) => 'backpressure-drain-required)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 200))
      ;; Exact queue sum == cap admitted
      (let ((d (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 200 56 256)))
        (check (async-spill-admission-decision-admitted? d) => #t)
        (check (async-spill-admission-decision-reason d) => 'admit-gpu-zero-async-spill)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 256))
      ;; Non-positive max-cap falls back to default 1.5 GiB policy cap
      (let ((d-ok (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 0 1000 0))
            (d-hi (async-spill-admit-enqueue
                    AsyncSpillRadixPolicy. 0 0 0 (+ +async-spill-default-max-inflight-host-bytes+ 1) 0)))
        (check (async-spill-admission-decision-admitted? d-ok) => #t)
        (check (async-spill-admission-decision-reason d-hi) => 'reject-exceeds-host-queue-cap))
      ;; Relaxed GPU-handle policy overrides forbid-gpu-handles-in-worker?
      (let ((d (async-spill-admit-enqueue RelaxedFencePolicy. 2 0 10 20 100)))
        (check (async-spill-admission-decision-admitted? d) => #t)
        (check (async-spill-admission-decision-next-inflight-bytes d) => 30)))

    (test-case "evaluate-commit-fence: gpu, cross-tenant, stale-epoch, dred-defeated, and clean commit"
      (let ((f (make-async-spill-fence-spec "tenant-a" 7 "cone-1" '("s1" "s2" "s3") "sha256-abc")))
        ;; GPU handle held
        (let ((v (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-a" 7 '() 1)))
          (check (async-spill-commit-verdict-commit-allowed? v) => #f)
          (check (async-spill-commit-verdict-reason v) => 'reject-gpu-handle-held)
          (check (async-spill-commit-verdict-defeated-hit-id v) => #f))
        ;; Cross-tenant hijack
        (let ((v (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-b" 7 '() 0)))
          (check (async-spill-commit-verdict-commit-allowed? v) => #f)
          (check (async-spill-commit-verdict-reason v) => 'reject-cross-tenant-hijack))
        ;; Stale epoch
        (let ((v (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-a" 8 '() 0)))
          (check (async-spill-commit-verdict-commit-allowed? v) => #f)
          (check (async-spill-commit-verdict-reason v) => 'cancel-stale-epoch))
        ;; DRed defeated constituent (returns first defeated id)
        (let ((v (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-a" 7 '("s9" "s2" "s3") 0)))
          (check (async-spill-commit-verdict-commit-allowed? v) => #f)
          (check (async-spill-commit-verdict-reason v) => 'cancel-dred-defeated)
          (check (async-spill-commit-verdict-defeated-hit-id v) => "s2"))
        ;; Clean commit allowed
        (let ((v (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-a" 7 '("s9") 0)))
          (check (async-spill-commit-verdict-commit-allowed? v) => #t)
          (check (async-spill-commit-verdict-reason v) => 'commit-allowed)
          (check (async-spill-commit-verdict-defeated-hit-id v) => #f))
        ;; Relaxed fence policy skips epoch & dred & gpu checks when disabled, still checks tenant
        (let ((v-ok (async-spill-evaluate-commit-fence RelaxedFencePolicy. f "tenant-a" 99 '("s2") 3))
              (v-no (async-spill-evaluate-commit-fence RelaxedFencePolicy. f "tenant-z" 99 '("s2") 3)))
          (check (async-spill-commit-verdict-commit-allowed? v-ok) => #t)
          (check (async-spill-commit-verdict-reason v-no) => 'reject-cross-tenant-hijack))))

    (test-case "policy-slot-dependencies traces declared POO slots"
      (let ((deps (async-spill-policy-slot-dependencies)))
        (check (pair? deps) => #t)
        (check (not (not (memq 'policy-id deps))) => #t)
        (check (not (not (memq 'max-inflight-host-bytes deps))) => #t)))))
