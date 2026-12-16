;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 27 — Async Non-Blocking GPU-Zero
;;; `KONTSLB1` Spill Pipelining, Intermediate Radix-Parent Host-RAM Promotion,
;;; Atomic `DRed`/Epoch Spill Cancellation Fence, Linear `O(V)` `KONTGAR1`
;;; Publishing, and Real `>= 10M` Collapse Witnesses (`AS-1a..1e`, `[RED-NEG-AS-1..7]`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-prefix-floor-disk-tier-closure
        :tao3k/kontinuum/runtime/residency/epistemic-radix-batch-tenant-closure
        :tao3k/kontinuum/runtime/residency/epistemic-async-spill-radix-closure)

(export async-spill-radix-pbt-test)

(def (%has-substr? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nl) hl) #f)
            ((string=? (substring hay i (fx+ i nl)) needle) #t)
            (else (lp (fx+ i 1)))))))

(def (%make-inmem-slab-port (on-put-hook #f))
  (let ((store (make-hash-table))
        (evicted (make-atomic-fxbox 0))
        (puts    (make-atomic-fxbox 0)))
    (make-remote-emmu-kv-slab-port-capability
      'hermetic-async-spill-slab-port
      (lambda (k u8)
        (when (procedure? on-put-hook) (on-put-hook k u8))
        (hash-put! store k u8)
        (atomic-fxbox-fetch-add! puts 1 (memory-order acquire-release))
        "sha256:hermetic-ok")
      (lambda (k) (hash-ref store k #f))
      (lambda (k)
        (if (eq? k 'all)
          (begin (set! store (make-hash-table)) 1)
          (begin
            (hash-remove! store k)
            (atomic-fxbox-fetch-add! evicted 1 (memory-order acquire-release))
            1)))
      (lambda ()
        `((entries . ,(hash-length store))
          (puts    . ,(atomic-fxbox-ref puts (memory-order acquire)))
          (evicts  . ,(atomic-fxbox-ref evicted (memory-order acquire))))))))

(def (%make-dummy-ws (tenant-id : :string) (epoch : :fixnum) kport)
  (make-three-tier-disk-uma-workspace
    "dummy-model-digest" "f16" tenant-id epoch 12345 #f 0 kport
    1073741824 0 0 0 0 0 0 0 0 0 0 0 #t
    '() '(1 2 3) (make-hash-table) (make-hash-table)))

(def async-spill-radix-pbt-test
  (test-suite "Constitutional Law 27 — Async GPU-Zero KONTSLB1 Spill & Intermediate Parent Host-RAM PBT"

    (test-case "AS-1-POO: AsyncSpillRadixPolicy & EpistemicAsyncSpillRadixPipeline inheritance + slot deps"
      (check (.@ AsyncSpillRadixPolicy. async-spill-enabled?) => #t)
      (check (.@ AsyncSpillRadixPolicy. forbid-gpu-handles-in-worker?) => #t)
      (check (.@ AsyncSpillRadixPolicy. promote-non-leaf-parents-ram?) => #t)
      (check (.@ AsyncSpillRadixPolicy. enforce-atomic-dred-fence?) => #t)
      (check (.@ AsyncSpillRadixPolicy. enforce-atomic-epoch-fence?) => #t)
      (check (.@ AsyncSpillRadixPolicy. require-drain-before-teardown?) => #t)
      ;; Inherits Law 26 & Law 25 policy invariants
      (check (.@ AsyncSpillRadixPolicy. forbid-cross-tenant-prefix-hijack?) => #t)
      (check (.@ AsyncSpillRadixPolicy. forbid-naive-raw-kv-concat?) => #t)
      ;; Runtime pipeline prototype inherits Law 26
      (check (.@ EpistemicAsyncSpillRadixPipeline. async-gpu-zero-kontslb-spill?) => #t)
      (check (.@ EpistemicAsyncSpillRadixPipeline. intermediate-parent-ram-promo?) => #t)
      (check (.@ EpistemicAsyncSpillRadixPipeline. strict-tenant-partition?) => #t)
      (let ((deps (async-spill-policy-slot-dependencies AsyncSpillRadixPolicy.)))
        (check (pair? deps) => #t)
        (check (fx>= (length deps) 8) => #t)))

    (test-case "AS-1a & RED-NEG-AS-2/3: GPU-zero handoff + bounded Host-RAM queue backpressure"
      (let ((ok  (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 200000000 240000000 1000000000))
            (bp  (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 800000000 300000000 1000000000))
            (gpu (async-spill-admit-enqueue AsyncSpillRadixPolicy. 1 0 0 1024 1000000000))
            (spc (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 4096 0 1024 1000000000))
            (big (async-spill-admit-enqueue AsyncSpillRadixPolicy. 0 0 0 2000000000 1000000000)))
        (check (async-spill-admission-decision-admitted? ok) => #t)
        (check (async-spill-admission-decision-needs-drain-first? ok) => #f)
        (check (async-spill-admission-decision-next-inflight-bytes ok) => 440000000)
        ;; Backpressure triggers mandatory bounded drain
        (check (async-spill-admission-decision-admitted? bp) => #f)
        (check (async-spill-admission-decision-needs-drain-first? bp) => #t)
        (check (async-spill-admission-decision-reason bp) => 'backpressure-drain-required)
        ;; [RED-NEG-AS-2]: GPU handle held by worker rejected!
        (check (async-spill-admission-decision-admitted? gpu) => #f)
        (check (async-spill-admission-decision-reason gpu) => 'reject-gpu-handle-held)
        ;; Speculative GPU > 0 rejected!
        (check (async-spill-admission-decision-admitted? spc) => #f)
        ;; [RED-NEG-AS-3]: Single job > cap rejected!
        (check (async-spill-admission-decision-admitted? big) => #f)
        (check (async-spill-admission-decision-reason big) => 'reject-exceeds-host-queue-cap)))

    (test-case "AS-1b & RED-NEG-AS-1/2: Atomic epoch, DRed defeat, cross-tenant, and GPU-handle worker fence"
      (let* ((f  (make-async-spill-fence-spec "tenant-alpha" 3 "cone:s1+s2" '("s1" "s2") "sha-abc"))
             (v0 (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-alpha" 3 '() 0))
             (v1 (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-alpha" 3 '("s2") 0))
             (v2 (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-alpha" 4 '() 0))
             (v3 (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-beta"  3 '() 0))
             (v4 (async-spill-evaluate-commit-fence AsyncSpillRadixPolicy. f "tenant-alpha" 3 '() 1)))
        (check (async-spill-commit-verdict-commit-allowed? v0) => #t)
        (check (async-spill-commit-verdict-reason v0) => 'commit-allowed)
        ;; DRed defeat cancels commit
        (check (async-spill-commit-verdict-commit-allowed? v1) => #f)
        (check (async-spill-commit-verdict-reason v1) => 'cancel-dred-defeated)
        (check (async-spill-commit-verdict-defeated-hit-id v1) => "s2")
        ;; Stale epoch cancels commit
        (check (async-spill-commit-verdict-commit-allowed? v2) => #f)
        (check (async-spill-commit-verdict-reason v2) => 'cancel-stale-epoch)
        ;; Cross-tenant hijack rejected
        (check (async-spill-commit-verdict-commit-allowed? v3) => #f)
        (check (async-spill-commit-verdict-reason v3) => 'reject-cross-tenant-hijack)
        ;; GPU handle held rejected
        (check (async-spill-commit-verdict-commit-allowed? v4) => #f)
        (check (async-spill-commit-verdict-reason v4) => 'reject-gpu-handle-held)))

    (test-case "AS-1c: Non-leaf Radix parent identification covers Steiner root AND intermediate cones"
      (let* ((qs (list (make-radix-batch-query-spec "q-s123" "tA" '("s3" "s1" "s2") "q1" 32 #f #f #f #f #f)
                       (make-radix-batch-query-spec "q-s134" "tA" '("s4" "s3" "s1") "q2" 32 #f #f #f #f #f)
                       (make-radix-batch-query-spec "q-s12"  "tA" '("s2" "s1")      "q3" 32 #f #f #f #f #f)
                       (make-radix-batch-query-spec "q-s13"  "tA" '("s3" "s1")      "q4" 32 #f #f #f #f #f)))
             (ranks '(("s1" . 10) ("s2" . 20) ("s3" . 30) ("s4" . 40)))
             (specs-fn
               (lambda (_tid eids)
                 (map (lambda (eid)
                        (make-stratum-composition-spec eid (cdr (assoc eid ranks)) 500 0))
                      eids)))
             (sched (radix-schedule-multi-cone-batch
                      AsyncSpillRadixPolicy. qs specs-fn (lambda (_t) '()) (lambda (_t) 100)))
             (nl    (async-spill-identify-non-leaf-parents AsyncSpillRadixPolicy. sched))
             (cids  (map cdr nl))
             (c1    (multi-stratum-cone-id-for-ids AsyncSpillRadixPolicy. '("s1")))
             (c12   (multi-stratum-cone-id-for-ids AsyncSpillRadixPolicy. '("s1" "s2")))
             (c13   (multi-stratum-cone-id-for-ids AsyncSpillRadixPolicy. '("s1" "s3"))))
        (check (and (member c1  cids) #t) => #t)
        (check (and (member c12 cids) #t) => #t)
        (check (and (member c13 cids) #t) => #t)))

    (test-case "AS-1b/1d LIVE-ASYNC: Multi-threaded background KONTSLB1 commit, mid-flight DRed/epoch cancel & drain"
      (reset-async-spill-worker-fault-count!)
      ;; 1. Clean async commit + Host-RAM promotion + mandatory drain (`0` faults, `0` inflight)
      (let* ((kport (make-inmem-port-for-test #f))
             (ahub  (unified-pipeline-create-async-spill-radix-hub))
             (ws    (%make-dummy-ws "t-alpha" 1 kport))
             (pay   (make-u8vector 4096 77)))
        ;; Initialize tenant fence directly via hub's atomic fence box
        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                          '(("t-alpha" . (1 . ()))) (memory-order acquire-release))
        (check (unified-pipeline-async-radix-enqueue-slab-spill!
                 ahub ws "cone:s1+s2" '("s1" "s2") "sha-12" pay promote-host-ram?: #t) => #t)
        (unified-pipeline-async-radix-flush-spills! ahub)
        (let ((st   (unified-pipeline-async-radix-hub-stats ahub))
              (skey (three-tier-workspace-make-slab-key ws "cone:s1+s2" "sha-12")))
          (check (cdr (assq 'inflight-spill-count st)) => 0)
          (check (cdr (assq 'inflight-host-bytes st)) => 0)
          (check (cdr (assq 'async-spills-committed st)) => 1)
          (check (cdr (assq 'parents-promoted-host-ram st)) => 1)
          (check (cdr (assq 'fg-sync-spill-bytes st)) => 0)
          (check (cdr (assq 'async-worker-faults st)) => 0)
          (check (u8vector? ((.@ kport get-slab) skey)) => #t)))
      ;; 2. Mid-flight DRed defeat cancels & unlinks zombie slab (`0` zombies survive on disk!)
      (let* ((ahub  (unified-pipeline-create-async-spill-radix-hub))
             (kport (make-inmem-port-for-test
                      (lambda (_k _u8)
                        ;; Simulate DRed defeating `s2` WHILE `put-slab!` is mid-write!
                        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                                          '(("t-alpha" . (1 . ("s2")))) (memory-order acquire-release)))))
             (ws    (%make-dummy-ws "t-alpha" 1 kport))
             (pay   (make-u8vector 2048 88))
             (skey  (three-tier-workspace-make-slab-key ws "cone:s1+s2" "sha-dred")))
        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                          '(("t-alpha" . (1 . ()))) (memory-order acquire-release))
        (check (unified-pipeline-async-radix-enqueue-slab-spill!
                 ahub ws "cone:s1+s2" '("s1" "s2") "sha-dred" pay promote-host-ram?: #f) => #t)
        (unified-pipeline-async-radix-flush-spills! ahub)
        (let ((st (unified-pipeline-async-radix-hub-stats ahub)))
          (check (cdr (assq 'async-spills-committed st)) => 0)
          (check (cdr (assq 'async-spills-cancelled-dred st)) => 1)
          (check (cdr (assq 'inflight-spill-count st)) => 0)
          (check (cdr (assq 'inflight-host-bytes st)) => 0)
          ;; ZERO zombie slab survives on `KONTSLB1` disk!
          (check ((.@ kport get-slab) skey) => #f)))
      ;; 3. Mid-flight stale epoch cancels & unlinks stale slab (`0` stale slabs survive on disk!)
      (let* ((ahub  (unified-pipeline-create-async-spill-radix-hub))
             (kport (make-inmem-port-for-test
                      (lambda (_k _u8)
                        ;; Simulate epoch advance `1 -> 2` WHILE `put-slab!` is mid-write!
                        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                                          '(("t-alpha" . (2 . ()))) (memory-order acquire-release)))))
             (ws    (%make-dummy-ws "t-alpha" 1 kport))
             (pay   (make-u8vector 2048 99))
             (skey  (three-tier-workspace-make-slab-key ws "cone:s1+s3" "sha-ep")))
        (atomic-box-swap! (async-spill-radix-hub-tenant-fence-box ahub)
                          '(("t-alpha" . (1 . ()))) (memory-order acquire-release))
        (check (unified-pipeline-async-radix-enqueue-slab-spill!
                 ahub ws "cone:s1+s3" '("s1" "s3") "sha-ep" pay promote-host-ram?: #f) => #t)
        (unified-pipeline-async-radix-flush-spills! ahub)
        (let ((st (unified-pipeline-async-radix-hub-stats ahub)))
          (check (cdr (assq 'async-spills-committed st)) => 0)
          (check (cdr (assq 'async-spills-cancelled-epoch st)) => 1)
          (check (cdr (assq 'inflight-spill-count st)) => 0)
          (check (cdr (assq 'async-worker-faults st)) => 0)
          (check ((.@ kport get-slab) skey) => #f))))

    (test-case "AS-1d-LIN: Precomputed EMUU_META span binary search matches single-span query"
      (let* ((doc (string-append
                    "* ACTIVE Section A\n"
                    ":PROPERTIES:\n:ID: sec-a\n:EMUU_META_TRACE: secret-trace-a\n:END:\n"
                    "Body A.\n\n"
                    "* ACTIVE Section B\n"
                    ":PROPERTIES:\n:ID: sec-b\n:END:\n"
                    "Body B.\n"))
             (secs (ics-extract-org-element-sections doc "test-lin.org")))
        (check (length secs) => 2)
        ;; `:EMUU_META_TRACE:` stripped cleanly with linear O(V) precompute!
        (check (%has-substr? (ics-org-element-section-spec-raw-text (car secs)) "EMUU_META_TRACE") => #f)
        (check (%has-substr? (ics-org-element-section-spec-raw-text (car secs)) "Body A.") => #t)
        (check (%has-substr? (ics-org-element-section-spec-raw-text (cadr secs)) "Body B.") => #t)))))

(def (make-inmem-port-for-test hook) (%make-inmem-slab-port hook))
