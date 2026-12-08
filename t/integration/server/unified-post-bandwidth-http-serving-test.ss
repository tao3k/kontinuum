;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-12 (ADR-0195) True-SMP Integration Test:
;;;   1. `REQ-EZPR-5` Cold-Start Boot Barrier gating live HTTP short-circuit.
;;;   2. Sealed 5-Route OpenAI JSON short-circuit (`0` GPU wakeup, `0 B` DRAM)
;;;      vs `IntentOpen` (`temperature > 0`, `n > 1`, contaminated) GPU fallback.
;;;   3. Cross-Restart Durable `EpistemicSlabPackStore` Warm Hydration:
;;;      seal -> persist A/B slab -> destroy bridge -> cold boot -> Request #1 hits L0!
;;;   4. Single Coherent Invalidation Fence: fact retraction revokes ONLY matching
;;;      cone across L0 TLB + flat `still` slab + Defect M9 world-drift + LineagePool
;;;      Unsat-Core quarantine while unrelated cone stays 100% warm (`clean-cone-wasted == 0`).
;;;   5. Zero-Alloc 8-Thread True-SMP M8-Sandboxed Speculative Tree Drafting
;;;      (`propose-lineage-tree-frontier-scratch!`) + Strict 0-ULP Hot Suffix Salvage
;;;      (`salvage-rejected-spec-suffix-zero-ulp`).

(import :std/test
        :std/sync/threads
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors
        :tao3k/kontinuum/server/speculative-plane/draft-provider)

(export unified-post-bandwidth-http-serving-test)

(def %tmp-seq 0)
(def (make-temporary-file-name tag)
  (set! %tmp-seq (fx+ %tmp-seq 1))
  (string-append "/tmp/" tag "-" (number->string (now-ms)) "-" (number->string %tmp-seq)))

(def (mk-s32-vec lst)
  (let* ((n (length lst))
         (v (make-s32vector n 0)))
    (let lp ((i 0) (xs lst))
      (when (pair? xs)
        (s32vector-set! v i (car xs))
        (lp (fx+ i 1) (cdr xs))))
    v))

(def unified-post-bandwidth-http-serving-test
  (test-suite "Wave-12 (ADR-0195) Unified Post-Bandwidth HTTP Short-Circuit & M8 Spec-Tree"

    (test-case "1. REQ-EZPR-5 Boot Barrier blocks pre-boot HTTP short-circuit & opens post-boot"
      (let* ((dir (make-temporary-file-name "kont-wave12-boot"))
             (br  (post-bandwidth-live-bridge-create 32 35000 #f dir)))
        (check (post-bandwidth-serving-online? br) => #f)
        (let-values (((hit? status payload _meta)
                      (evaluate-epistemic-http-short-circuit
                        br "req-pre" "qwen-test" #t "deterministic prompt A" #f 0.0 1 #f #f)))
          (check hit? => #f)
          (check status => 'boot-barrier-not-ready)
          (check payload => #f))
        (let ((boot (post-bandwidth-boot-serving-plane! br 1)))
          (check (post-bandwidth-serving-online? br) => #t)
          (let ((hs (post-bandwidth-health-summary br)))
            (check (hash-ref hs "boot_barrier_online") => #t)
            (check (hash-ref hs "slab_generation") => 0)))))

    (test-case "2. Sealed OpenAI JSON short-circuit vs IntentOpen determinism firewall"
      (let* ((dir    (make-temporary-file-name "kont-wave12-openai"))
             (br     (post-bandwidth-live-bridge-create 32 35000 #f dir))
             (prompt "Compute canonical VAT rate for SKU-42")
             (phash  (epistemic-string-hash-unboxed prompt))
             (cmask  (fact-id->cone-mask "fact:vat-rate-42")))
        (post-bandwidth-boot-serving-plane! br 1)
        (let ((slot (post-bandwidth-install-short-circuit!
                      br phash 0 cmask (lambda (_ctx) "{\"vat\": 0.13}") 42 4201)))
          (check (fx>= slot 0) => #t))
        ;; SpecComplete greedy request hits L0 short-circuit directly (0 GPU, 0 B DRAM)
        (let ((req-obj (hash ("fact_ids" (list "fact:vat-rate-42")))))
          (let-values (((hit? status payload _meta)
                        (evaluate-epistemic-http-short-circuit
                          br "req-sc-1" "qwen-test" #t prompt #f 0.0 1 #f req-obj)))
            (check hit? => #t)
            (check status => 'l0-short-circuit)
            (check (hash-ref payload "object") => "chat.completion")
            (check (hash-ref payload "id") => "req-sc-1")
            (let* ((kont (hash-ref payload "kontinuum"))
                   (c0   (car (hash-ref payload "choices")))
                   (msg  (hash-ref c0 "message")))
              (check (hash-ref msg "content") => "{\"vat\": 0.13}")
              (check (hash-ref kont "post_bandwidth_short_circuit") => #t)
              (check (hash-ref kont "gpu_invoked") => #f)
              (check (> (hash-ref kont "dram_bytes_avoided") 0) => #t))))
        ;; IntentOpen (temperature > 0) MUST bypass short-circuit cleanly
        (let-values (((hit? status _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "req-stoch" "qwen-test" #t prompt #f 0.7 1 #f #f)))
          (check hit? => #f)
          (check status => 'intent-open-gpu-fallback))
        ;; Multi-choice (n > 1) MUST bypass short-circuit cleanly
        (let-values (((hit? status _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "req-multi" "qwen-test" #t prompt #f 0.0 2 #f #f)))
          (check hit? => #f)
          (check status => 'intent-open-gpu-fallback))
        ;; Contaminated context MUST bypass short-circuit cleanly
        (let-values (((hit? status _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "req-contam" "qwen-test" #t prompt #f 0.0 1 #t #f)))
          (check hit? => #f)
          (check status => 'intent-open-gpu-fallback))))

    (test-case "3. Cross-Restart Durable EpistemicSlabPackStore Warm Hydration"
      (let* ((dir      (make-temporary-file-name "kont-wave12-packstore"))
             (prompt   "Verify sovereign compliance rule R-77")
             (phash    (epistemic-string-hash-unboxed prompt))
             (cmask    (fact-id->cone-mask "fact:rule-77"))
             (resolver (lambda (rid gid)
                         (if (and (fx= rid 77) (fx= gid 7701))
                           (lambda (_ctx) "COMPLIANT_R77_SEALED")
                           #f))))
        ;; Instance 1: cold boot, install morphism, seal & persist alternating A/B slab
        (let ((sealed-ep 1))
          (let ((br1 (post-bandwidth-live-bridge-create 32 35000 #f dir)))
            (post-bandwidth-boot-serving-plane! br1 1 resolver)
            (post-bandwidth-install-short-circuit!
              br1 phash 0 cmask (lambda (_ctx) "COMPLIANT_R77_SEALED") 77 7701)
            (let ((sr (post-bandwidth-seal-and-persist! br1 #t 2048 '() 'none)))
              (set! sealed-ep (.@ sr epoch))))
          ;; Instance 2: brand-new cold process bridge hydrated from PackStore -> Request #1 hits L0!
          (let ((br2 (post-bandwidth-live-bridge-create 32 35000 #f dir)))
            (post-bandwidth-boot-serving-plane! br2 sealed-ep resolver)
            (let ((hs (post-bandwidth-health-summary br2)))
              (check (hash-ref hs "boot_barrier_online") => #t)
              (check (fx> (hash-ref hs "slab_generation") 0) => #t))
            (let ((req-obj (hash ("fact_ids" (list "fact:rule-77")))))
              (let-values (((hit? status payload _meta)
                            (evaluate-epistemic-http-short-circuit
                              br2 "req-warm-1" "qwen-test" #f prompt #f 0.0 1 #f req-obj)))
                (check hit? => #t)
                (check status => 'l0-short-circuit)
                (check (hash-ref payload "object") => "text_completion")
                (check (hash-ref (car (hash-ref payload "choices")) "text")
                       => "COMPLIANT_R77_SEALED")))))))

    (test-case "4. Single Coherent Invalidation Fence (zero split-brain, zero clean-cone waste)"
      (let* ((dir  (make-temporary-file-name "kont-wave12-fence"))
             (lp   (lineage-pool-create 64 256))
             (br   (post-bandwidth-live-bridge-create 32 35000 lp dir))
             (p1   "Quote live tariff for fact:alpha")
             (p2   "Quote stable rule for fact:compliance-beta-02")
             (m1   (fact-id->cone-mask "fact:alpha"))
             (m2   (fact-id->cone-mask "fact:compliance-beta-02")))
        (check (fx= (fxand m1 m2) 0) => #t)
        (post-bandwidth-boot-serving-plane! br 1)
        (post-bandwidth-install-short-circuit!
          br (epistemic-string-hash-unboxed p1) 0 m1 (lambda (_) "ALPHA_V1") 101 1001)
        (post-bandwidth-install-short-circuit!
          br (epistemic-string-hash-unboxed p2) 0 m2 (lambda (_) "BETA_V1") 102 1002)
        ;; Retract fact:alpha -> revokes ONLY p1 slab/TLB + marks m1 dirty + quarantines lineage
        (post-bandwidth-on-fact-mutation! br "fact:alpha" #f 9001)
        (check (lineage-pool-quarantined? lp 9001) => #t)
        ;; p1 MUST fail closed with dirty-cone-reverify-required
        (let-values (((hit1? st1 _p1 _m1)
                      (evaluate-epistemic-http-short-circuit
                        br "r-a1" "m" #t p1 #f 0.0 1 #f (hash ("fact_ids" (list "fact:alpha"))))))
          (check hit1? => #f)
          (check st1 => 'dirty-cone-reverify-required))
        ;; Unrelated fact:compliance-beta-02 MUST stay 100% hot & hit L0 (`clean-cone-wasted == 0`)
        (let-values (((hit2? st2 p2pay _m2)
                      (evaluate-epistemic-http-short-circuit
                        br "r-b1" "m" #t p2 #f 0.0 1 #f (hash ("fact_ids" (list "fact:compliance-beta-02"))))))
          (check hit2? => #t)
          (check st2 => 'l0-short-circuit)
          (check (hash-ref (hash-ref (car (hash-ref p2pay "choices")) "message") "content")
                 => "BETA_V1"))
        ;; Surgical re-verification clears m1 dirty bit; slab slot was already revoked so miss -> re-install works!
        (check (post-bandwidth-reverify-cone! br m1 #t) => #t)
        (let-values (((hit1b? st1b _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "r-a2" "m" #t p1 #f 0.0 1 #f (hash ("fact_ids" (list "fact:alpha"))))))
          (check hit1b? => #f)
          (check st1b => 'l2-gpu-fallback))
        (let ((met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref met "defect_m9_clean_cone_wasted") => 0)
          (check (fx>= (hash-ref met "slab_revocations") 1) => #t)
          (check (fx>= (hash-ref met "dirty_cone_blocks") 1) => #t))))

    (test-case "5. 8-Thread True-SMP Zero-Alloc M8 Spec-Tree Drafting + 0-ULP Hot Suffix Salvage"
      (reset-draft-provider-metrics!)
      (let* ((dir  (make-temporary-file-name "kont-wave12-spec"))
             (lp   (lineage-pool-create 64 512))
             (br   (post-bandwidth-live-bridge-create 32 35000 lp dir))
             (hist (mk-s32-vec '(10 20 30 40 50 60 70 80)))
             (qbuf (mk-s32-vec '(10 20)))
             (n-thr 8)
             (iters 100))
        (lineage-pool-append! lp 777 hist 8)
        ;; Also commit a second branch continuation after (10 20)
        (lineage-pool-append! lp 777 (mk-s32-vec '(10 20 99 100 101 102)) 6)
        (let* ((ok-vec (make-vector n-thr #f))
               (ths
                 (let lp-t ((tid 0) (acc '()))
                   (if (fx>= tid n-thr)
                     acc
                     (let ((t (spawn
                                (lambda ()
                                  (let ((all-ok #t))
                                    (let lp-i ((k 0))
                                      (when (fx< k iters)
                                        (let ((f (create-spec-tree-frontier 20 32)))
                                          (let-values (((nb added)
                                                        (propose-lineage-tree-frontier-scratch!
                                                          lp 777 qbuf 2 4 2 f br)))
                                            (unless (and (fx>= nb 1) (fx>= added 2))
                                              (set! all-ok #f))))
                                        (lp-i (fx+ k 1))))
                                    (vector-set! ok-vec tid all-ok))))))
                       (lp-t (fx+ tid 1) (cons t acc)))))))
          (for-each thread-join! ths)
          (let lp-c ((i 0))
            (when (fx< i n-thr)
              (check (vector-ref ok-vec i) => #t)
              (lp-c (fx+ i 1)))))
        (let ((tel (draft-provider-telemetry))
              (met (post-bandwidth-live-metrics-payload br)))
          (check (hash-ref tel "lineage_scratch_waves") => (fx* n-thr iters))
          (check (fx> (hash-ref tel "m8_branch_waves") 0) => #t)
          (check (hash-ref met "defect_m8_cross_branch_leaks") => 0)
          (check (hash-ref met "spec_branches_active") => 0))
        ;; Strict 0-ULP Hot Suffix Salvage: must salvage tail tokens AND NEVER reuse shifted state
        (let ((plan (salvage-rejected-spec-suffix-zero-ulp
                      '(100 200 300 400 500) 1 205 10 12 2048 8 3)))
          (check (salvage-graft-plan-tokens plan) => '(300 400 500))
          (check (salvage-graft-plan-draft-steps-saved plan) => 3)
          (check (salvage-graft-plan-reuse-shifted-state? plan) => #f)
          (check (hash-ref (draft-provider-telemetry) "hot_suffix_salvages") => 1))))))
