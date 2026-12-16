;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 23 Hermetic Property-Based Tests:
;;; Zero-Copy Streaming `KONTSLB1` Framing & Causal-Graph (`Org/GQL`) GPU-Zero
;;; Asynchronous Lookahead Tier-2 Prefetching
;;; (`ZP-1a..1b`, `CP-2a..2e`, `[RED-NEG-CL-1..7]`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 make-hermetic-host-storage-capability
                 with-host-storage-capability
                 host-storage-write-file-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 make-hermetic-host-crypto-capability
                 with-host-crypto-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-emmu-kv-slab-codec
        :tao3k/kontinuum/runtime/residency/epistemic-causal-lookahead-disk-closure)

(export streaming-kontslb-causal-lookahead-pbt-test)

(def (%make-sample-live-q
       (mdig : :string := "model-gemma4")
       (afp  : :fixnum := 12345)
       (kvdt : :string := "f16")
       (ten  : :string := "tenant-a")
       (ep   : :fixnum := 1)
       (eid  : :string := "sec-injector")
       (tsha : :string := "tok-sha-abc")
       (gdn? : :boolean := #f)
       (nrec : :fixnum := 0))
  (make-tier-disk-live-query mdig afp kvdt ten ep eid tsha gdn? nrec))

(def (%make-sample-fence
       (gen  : :fixnum := 7)
       (mdig : :string := "model-gemma4")
       (afp  : :fixnum := 12345)
       (kvdt : :string := "f16")
       (ten  : :string := "tenant-a")
       (ep   : :fixnum := 1)
       (eid  : :string := "sec-injector")
       (tsha : :string := "tok-sha-abc")
       (sha? : :boolean := #t)
       (hdr? : :boolean := #t)
       (nrec : :fixnum := 0)
       (hb   : :integer := 33554432)
       (sgb  : :integer := 0))
  (make-causal-prefetch-fence-record
    gen mdig afp kvdt ten ep eid tsha sha? hdr? nrec hb sgb))

(def streaming-kontslb-causal-lookahead-pbt-test
  (test-suite "Constitutional Law 23: Streaming KONTSLB1 & Causal-Graph GPU-Zero Lookahead"

    (test-case "ZP-1a/1b & [RED-NEG-CL-7]: Streaming KONTSLB1 header pre-rejects before allocation & bounds chunk <= 4 MiB"
      ;; Valid 64 MiB slab -> admitted with chunk <= 4 MiB
      (let* ((p-ok (make-stream-kslab-header-probe #t #t 1 (+ 64 67108864) 67108864 134217728))
             (d-ok (streaming-kslab-admit-header StreamingKontslbCodecPolicy. p-ok)))
        (check (stream-kslab-header-decision-admit? d-ok) => #t)
        (check (stream-kslab-header-decision-alloc-bytes d-ok) => 67108864)
        (check (<= (stream-kslab-header-decision-chunk-bytes d-ok) +kslab-stream-chunk-cap+) => #t))
      ;; [RED-NEG-CL-7] Corrupt magic, non-regular/symlink, bad version, size mismatch, oversized -> 0 B alloc!
      (for-each
        (lambda (probe)
          (let ((d (streaming-kslab-admit-header StreamingKontslbCodecPolicy. probe)))
            (check (stream-kslab-header-decision-admit? d) => #f)
            (check (stream-kslab-header-decision-alloc-bytes d) => 0)))
        (list
          (make-stream-kslab-header-probe #f #t 1 4096 4032 1000000)
          (make-stream-kslab-header-probe #t #f 1 4096 4032 1000000)
          (make-stream-kslab-header-probe #t #t 2 4096 4032 1000000)
          (make-stream-kslab-header-probe #t #t 1 1000 4032 1000000)
          (make-stream-kslab-header-probe #t #t 1 (+ 64 2000000) 2000000 1000000))))

    (test-case "CP-2a & [RED-NEG-CL-1..2]: Causal-Graph lookahead skips residents, rejects defeated & oversized, allocates 0 B GPU"
      (let ((edges '(("sec-a" . "sec-b")
                     ("sec-a" . "sec-c")
                     ("sec-b" . "sec-d")
                     ("sec-c" . "sec-e")))
            (sizes '(("sec-a" . 32000000)
                     ("sec-b" . 32000000)
                     ("sec-c" . 32000000)
                     ("sec-d" . 96000000)
                     ("sec-e" . 32000000))))
        ;; Normal causal successor sec-b (not resident, not defeated) admitted with speculative_gpu_bytes = 0!
        (let ((p1 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-a" edges '("sec-a") '() sizes 85000000 64000000 0)))
          (check (causal-lookahead-candidate-plan-launch? p1) => #t)
          (check (causal-lookahead-candidate-plan-candidate-entity-id p1) => "sec-b")
          (check (causal-lookahead-candidate-plan-speculative-gpu-bytes p1) => 0))
        ;; [RED-NEG-CL-1] If sec-b is defeated via DRed, skips sec-b and picks admissible sec-c; if all defeated, rejects!
        (let ((p2 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-a" edges '("sec-a") '("sec-b") sizes 85000000 64000000 0))
              (p3 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-a" edges '("sec-a") '("sec-b" "sec-c") sizes 85000000 64000000 0)))
          (check (causal-lookahead-candidate-plan-launch? p2) => #t)
          (check (causal-lookahead-candidate-plan-candidate-entity-id p2) => "sec-c")
          (check (causal-lookahead-candidate-plan-launch? p3) => #f)
          (check (causal-lookahead-candidate-plan-reason p3) => 'causal-successor-defeated-rejected))
        ;; Already resident in Tier-1 -> zero redundant NVMe prefetch!
        (let ((p4 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-a" edges '("sec-a" "sec-b" "sec-c") '() sizes 85000000 64000000 0)))
          (check (causal-lookahead-candidate-plan-launch? p4) => #f)
          (check (causal-lookahead-candidate-plan-reason p4) => 'causal-successor-already-tier1-resident))
        ;; [RED-NEG-CL-2] Oversized causal successor exceeding max_uma_bytes OR max_prefetch_host_bytes rejected!
        (let ((p5 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-b" edges '("sec-b") '() sizes 85000000 128000000 0))
              (p6 (causal-lookahead-pick-candidate
                    CausalLookaheadPrefetchPolicy. "sec-c" edges '("sec-c") '() sizes 85000000 64000000 40000000)))
          (check (causal-lookahead-candidate-plan-launch? p5) => #f)
          (check (causal-lookahead-candidate-plan-reason p5) => 'causal-successor-exceeds-budget-rejected)
          (check (causal-lookahead-candidate-plan-launch? p6) => #f)
          (check (causal-lookahead-candidate-plan-reason p6) => 'causal-successor-exceeds-budget-rejected))))

    (test-case "CP-2b..2e & [RED-NEG-CL-3..6]: Commit-time 7-axis + freshness + anti-zombie + mispredict + GDN gates"
      ;; Exact match -> promote-zero-fg-io (0 fg disk read, 0 fg sha256, 0 speculative GPU)
      (let* ((q-ok (%make-sample-live-q))
             (f-ok (%make-sample-fence))
             (pr   (causal-lookahead-evaluate-promote
                     CausalLookaheadPrefetchPolicy. 'ready f-ok 7 q-ok #f)))
        (check (causal-prefetch-promotion-plan-decision pr) => 'promote-zero-fg-io)
        (check (causal-prefetch-promotion-plan-fg-disk-read-bytes pr) => 0)
        (check (causal-prefetch-promotion-plan-fg-sha256-bytes pr) => 0)
        (check (causal-prefetch-promotion-plan-speculative-gpu-bytes pr) => 0))
      ;; [RED-NEG-CL-3] In-flight graph-epoch bump OR generation bump -> reject fail-closed!
      (let ((pr-ep  (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready (%make-sample-fence) 7
                      (%make-sample-live-q "model-gemma4" 12345 "f16" "tenant-a" 2) #f))
            (pr-gen (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready (%make-sample-fence 7) 8
                      (%make-sample-live-q) #f)))
        (check (causal-prefetch-promotion-plan-decision pr-ep) => 'reject-stale-or-defeated)
        (check (causal-prefetch-promotion-plan-decision pr-gen) => 'reject-stale-or-defeated))
      ;; [RED-NEG-CL-4] In-flight DRed defeat -> reject fail-closed (no zombie!)
      (let ((pr-def (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready (%make-sample-fence) 7
                      (%make-sample-live-q) #t)))
        (check (causal-prefetch-promotion-plan-decision pr-def) => 'reject-stale-or-defeated)
        (check (causal-prefetch-promotion-plan-reason pr-def) => 'prefetch-entity-defeated-inflight))
      ;; [RED-NEG-CL-5] Cross-tenant / cross-model / tamper / non-zero speculative GPU -> reject fail-closed!
      (for-each
        (lambda (bad-f)
          (let ((pr (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready bad-f 7 (%make-sample-live-q) #f)))
            (check (causal-prefetch-promotion-plan-decision pr) => 'reject-stale-or-defeated)))
        (list
          (%make-sample-fence 7 "model-other" 12345 "f16" "tenant-a")
          (%make-sample-fence 7 "model-gemma4" 12345 "f16" "tenant-evil")
          (%make-sample-fence 7 "model-gemma4" 12345 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #f #t)
          (%make-sample-fence 7 "model-gemma4" 12345 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t #f)
          (%make-sample-fence 7 "model-gemma4" 12345 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t #t 0 33554432 4096)))
      ;; [RED-NEG-CL-6] Misprediction -> discard-mispredicted!
      (let ((pr-mis (causal-lookahead-evaluate-promote
                      CausalLookaheadPrefetchPolicy. 'ready (%make-sample-fence) 7
                      (%make-sample-live-q "model-gemma4" 12345 "f16" "tenant-a" 1 "sec-optical") #f)))
        (check (causal-prefetch-promotion-plan-decision pr-mis) => 'discard-mispredicted))
      ;; CP-2e: Hybrid GDN model requires recur-buf-count > 0!
      (let ((pr-gdn-bad (causal-lookahead-evaluate-promote
                          CausalLookaheadPrefetchPolicy. 'ready
                          (%make-sample-fence 7 "model-jev" 999 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t #t 0)
                          7 (%make-sample-live-q "model-jev" 999 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t 48) #f))
            (pr-gdn-ok  (causal-lookahead-evaluate-promote
                          CausalLookaheadPrefetchPolicy. 'ready
                          (%make-sample-fence 7 "model-jev" 999 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t #t 48)
                          7 (%make-sample-live-q "model-jev" 999 "f16" "tenant-a" 1 "sec-injector" "tok-sha-abc" #t 48) #f)))
        (check (causal-prefetch-promotion-plan-decision pr-gdn-bad) => 'reject-stale-or-defeated)
        (check (causal-prefetch-promotion-plan-decision pr-gdn-ok) => 'promote-zero-fg-io)))

    (test-case "Live Hermetic Streaming KONTSLB1 Roundtrip, Pre-Reject, Early Cancel & Tamper Rejection"
      (let ((vfs    (make-hermetic-host-storage-capability))
            (crypto (make-hermetic-host-crypto-capability)))
        (with-host-storage-capability vfs
          (lambda ()
            (with-host-crypto-capability crypto
              (lambda ()
                (let* ((kroot "/vfs/law23-kslab")
                       (port  (make-persistent-emmu-kv-slab-port kroot max-entries: 4))
                       (key1  (make-physical-emmu-kv-slab-key "m-g4" "f16" "emkv2:sec-a|ep:1" "ten-a"))
                       (key2  (make-physical-emmu-kv-slab-key "m-g4" "f16" "emkv2:sec-a|ep:1" "ten-evil"))
                       (pay   (let ((u (make-u8vector 16384 0)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i 16384))
                                  (u8vector-set! u i (fxand (fx* i 37) #xFF)))
                                u))
                       (dig   ((.@ port put-slab!) key1 pay))
                       (got   ((.@ port get-slab) key1)))
                  (check (string? dig) => #t)
                  (check (u8vector? got) => #t)
                  (check (u8vector-length got) => 16384)
                  (check (u8vector-ref got 12345) => (u8vector-ref pay 12345))
                  ;; Foreign tenant misses cleanly!
                  (check ((.@ port get-slab) key2) => #f)
                  ;; Cancellable read returns 'cancelled immediately when cancel-pred is #t!
                  (check (emmu-kv-disk-accelerator-read-verified-cancellable
                           kroot key1 (lambda () #t) yield-between-chunks?: #f)
                         => 'cancelled)
                  ;; Cancellable read succeeds when cancel-pred is #f!
                  (let ((got2 (emmu-kv-disk-accelerator-read-verified-cancellable
                                kroot key1 (lambda () #f) yield-between-chunks?: #f)))
                    (check (u8vector? got2) => #t)
                    (check (u8vector-length got2) => 16384))
                  ;; Corrupt header pre-rejection increments `header-prerejects` & returns #f!
                  (let* ((khex (hex-encode
                                 (host-crypto-sha256
                                   (string->bytes "EMMU-KV-SLAB-V1|m-g4|f16|emkv2:sec-a|ep:1|ten-a"))))
                         (kpth (string-append kroot "/" (substring khex 0 2) "/" khex ".kslab"))
                         (bad  (make-u8vector 128 9)))
                    (host-storage-write-file-u8vector kpth bad)
                    (check ((.@ port get-slab) key1) => #f)
                    (let ((st ((.@ port slab-stats))))
                      (check (>= (cdr (assq 'header-prerejects st)) 1) => #t))))))))))

    (test-case "ZP-1c: Origin-aligned beyond-SWA live-tail checkpoint bounds SWA to O(swa_win) while preserving Global full span"
      (let* ((swa-ly  (make-ics-gpu-attn-layer-info 0 1 2 3 16 8 256 256 10000.0 3072 1024 0 0 'f16))
             (glob-ly (make-ics-gpu-attn-layer-info 5 10 11 12 16 2 512 512 1000000.0 4096 0 0 0 'f16))
             (topo    (make-ics-gpu-topology 1 1024 1 0 #f 512 (vector swa-ly glob-ly))))
        (check (ics-emmu-kv-checkpoint-admissible? topo 1548) => #t)
        (check (ics-emmu-kv-checkpoint-admissible? topo 4097) => #f)
        ;; Global layer keeps full [0 .. 1548)
        (let-values (((gst glen) (ics-layer-checkpoint-span glob-ly 1548)))
          (check gst => 0)
          (check glen => 1548))
        ;; SWA layer beyond 1024 keeps ONLY live tail [523 .. 1548) (length = 1025 = swa_win + 1!)
        (let-values (((sst slen) (ics-layer-checkpoint-span swa-ly 1548)))
          (check sst => 523)
          (check slen => 1025)
          (check (+ sst slen) => 1548))
        ;; Wrapped SWA beyond kv_cap = 3072 falls back to full physical ring [0 .. 3072)
        (let-values (((wst wlen) (ics-layer-checkpoint-span swa-ly 3500)))
          (check wst => 0)
          (check wlen => 3072))))

    (test-case "POO / CLOS-MOP Inheritance & Slot Dependency Traceability"
      (let ((deps (causal-lookahead-policy-slot-dependencies)))
        (check (pair? deps) => #t)
        (check (.@ CausalLookaheadPrefetchPolicy. gpu-zero-speculative-prefetch?) => #t)
        (check (.@ EpistemicCausalLookaheadDiskPipeline. gpu-zero-speculative-prefetch?) => #t)
        (check (procedure? (.@ EpistemicCausalLookaheadDiskPipeline. .causal-lookahead-focal-switch!)) => #t)
        (check (procedure? (.@ EpistemicCausalLookaheadDiskPipeline. .three-tier-focal-switch!)) => #t)))))
