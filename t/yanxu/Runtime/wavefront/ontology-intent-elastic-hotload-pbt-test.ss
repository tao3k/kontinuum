;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Structural Contract Verification for Hardware-Adaptive Elastic Surge
;;; Hot-Loading, Ontology-Memory 3-Plane Intent Residency & Zero-Zombie Causal
;;; Unload, Prefill-Squatter-Free Continuous Hot-Reload, and Async Overlap /
;;; Wave-Union Amortization (`OEH-1..OEH-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/func
                 make-default-context-ontology-contract
                 context-ontology-contract-extend
                 context-ontology-resolve-edge-role
                 context-ontology-role-plane)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab-lookup-surge-slot
                 lumi-nocache-slab-surge-live-at
                 lumi-nocache-slab-surge-live-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-intent-hot-loader
                 OntologyIntentHotLoader.))

(export ontology-intent-elastic-hotload-pbt-test)

(def (make-lcg seed)
  (let ((s seed))
    (lambda (bound)
      (set! s (fxand (fx+ (fx* (fxand s #x7FFFFF) 1103515245) 12345) #x3FFFFFFF))
      (if (fx<= bound 1) 0 (fxremainder s bound)))))

(def ontology-intent-elastic-hotload-pbt-test
  (test-suite "OEH-1..4: Hardware-Adaptive Elastic Hot-Load, Ontology Intent & Async Overlap"

    (test-case "POO inheritance chain extends Std.Contracts Shannon mixins cleanly"
      (check (shannon-source-channel-contract-valid? ewm.AdaptiveElasticResidencyPolicy.) => #t)
      (check (shannon-source-channel-contract-valid? OntologyIntentHotLoader.) => #t)
      (check (.@ ewm.AdaptiveElasticResidencyPolicy. zero-hardcoded-ram-floor?) => #t)
      (check (.@ ewm.AdaptiveElasticResidencyPolicy. instant-pressure-contraction?) => #t)
      (check (.@ ewm.AdaptiveElasticResidencyPolicy. zero-nvme-t2-blit-promotion?) => #t)
      (check (.@ OntologyIntentHotLoader. delegates-ontology-to-lab?) => #t)
      (check (.@ OntologyIntentHotLoader. zero-domain-hardcoding?) => #t))

    (test-case "OEH-1: Hardware-adaptive Base Floor scales across 16/32/64 GiB with zero hardcoded 4G ceiling"
      (let* ((e16 (ewm.oeh-adaptive-envelope 16384 7000 1200 300 30 128 8 3148 0 0 0))
             (e32 (ewm.oeh-adaptive-envelope 32768 14000 1800 500 30 128 8 3148 0 0 0))
             (e64 (ewm.oeh-adaptive-envelope 65536 30000 1800 500 30 128 8 3148 0 0 0))
             (act (ewm.oeh-adaptive-envelope 32768 14000 1800 500 30 128 8 3148 0 0 6000))
             (prs (ewm.oeh-adaptive-envelope 32768 14000 1800 500 30 128 8 3148 1 0 6000))
             (swp (ewm.oeh-adaptive-envelope 32768 14000 1800 500 30 128 8 3148 0 1 6000)))
        ;; Base floor adapts monotonically to host RAM (strictly < 4 GiB on 32 GiB Mac!)
        (check (< (ewm.oeh-adaptive-envelope-plan-base-floor-mib e16)
                  (ewm.oeh-adaptive-envelope-plan-base-floor-mib e32)) => #t)
        (check (< (ewm.oeh-adaptive-envelope-plan-base-floor-mib e32) 4096) => #t)
        (check (> (ewm.oeh-adaptive-envelope-plan-base-floor-mib e64)
                  (ewm.oeh-adaptive-envelope-plan-base-floor-mib e32)) => #t)
        ;; Idle intent -> 0 surge
        (check (ewm.oeh-adaptive-envelope-plan-surge-extra-mib e32) => 0)
        (check (ewm.oeh-adaptive-envelope-plan-surge-t1-cap e32) => 0)
        ;; Active calm intent on 32 GiB Mac -> surges +2..3 GiB extra capacity cleanly!
        (check (> (ewm.oeh-adaptive-envelope-plan-surge-extra-mib act) 2000) => #t)
        (check (> (ewm.oeh-adaptive-envelope-plan-surge-t1-cap act) 15) => #t)
        ;; OS pressure or swapout -> instantaneous contraction to 0 surge!
        (check (ewm.oeh-adaptive-envelope-plan-surge-extra-mib prs) => 0)
        (check (ewm.oeh-adaptive-envelope-plan-surge-t1-cap prs) => 0)
        (check (ewm.oeh-adaptive-envelope-plan-surge-extra-mib swp) => 0)
        (check (ewm.oeh-adaptive-envelope-plan-surge-t1-cap swp) => 0))
      ;; 500 randomized PBT checks on OEH-1 conservation bounds
      (let ((r (make-lcg 20261230)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 500))
          (let* ((tr  (fx* (fx+ 8 (r 120)) 1024))
                 (av  (r (fx+ tr 1)))
                 (dm  (fx+ 256 (r 2560)))
                 (km  (fx+ 128 (r 1024)))
                 (nl  (fx+ 1 (r 48)))
                 (ne  (fx+ 8 (r 248)))
                 (tk  (fxmin ne (fx+ 1 (r 8))))
                 (sk  (fx+ 256 (r 4096)))
                 (pr  (r 3))
                 (sw  (r 3))
                 (dem (if (fx= (r 3) 0) 0 (r 10001)))
                 (e   (ewm.oeh-adaptive-envelope tr av dm km nl ne tk sk pr sw dem))
                 (hws (quotient (* tr 65) 100)))
            (check (<= (+ (ewm.oeh-adaptive-envelope-plan-base-floor-mib e)
                          (ewm.oeh-adaptive-envelope-plan-surge-extra-mib e))
                       hws) => #t)
            (check (<= (ewm.oeh-adaptive-envelope-plan-surge-extra-mib e)
                       (quotient (* av 35) 100)) => #t)
            (check (<= (+ (ewm.oeh-adaptive-envelope-plan-base-t1-cap e)
                          (ewm.oeh-adaptive-envelope-plan-surge-t1-cap e))
                       ne) => #t)
            (when (or (fx> pr 0) (fx> sw 0) (fx= dem 0))
              (check (ewm.oeh-adaptive-envelope-plan-surge-extra-mib e) => 0)
              (check (ewm.oeh-adaptive-envelope-plan-surge-t1-cap e) => 0))))))

    (test-case "OEH-2: Open-Ontology 3-Plane Algebra (agentic-ai-lab) & Zero-Zombie Causal Unload"
      (let* ((base (make-default-context-ontology-contract))
             (ext  (context-ontology-contract-extend
                     base
                     edge-roles: '(("REFINES_PROOF" transitions forward)
                                   ("REFUTED_BY" invalidate reverse)))))
        (let-values (((rl-tr dir-tr) (context-ontology-resolve-edge-role ext "REFINES_PROOF"))
                     ((rl-rf dir-rf) (context-ontology-resolve-edge-role ext "REFUTED_BY")))
          (check rl-tr => 'transitions)
          (check dir-tr => 'forward)
          (check (context-ontology-role-plane rl-tr) => 'kinetic)
          (check rl-rf => 'invalidate)
          (check dir-rf => 'reverse)
          (check (context-ontology-role-plane rl-rf) => 'dynamic))
        ;; Base-Core frame invariance even on defeat
        (check (ewm.oeh-ontology-residency-action #t 2 0 #t #t 0 65536 4096) => 0)
        ;; Pinned dynamic slot defers unload (0 UAF)
        (check (ewm.oeh-ontology-residency-action #f 2 0 #t #f 2 65536 4096) => 2)
        ;; Unpinned defeated/closed dynamic slot -> deterministic causal unload (0 zombie)
        (check (ewm.oeh-ontology-residency-action #f 2 0 #t #f 0 65536 4096) => 1)
        (check (ewm.oeh-ontology-residency-action #f 0 0 #f #t 0 65536 4096) => 1)
        ;; Focal hop=0 -> SURGE_HOT_LOAD (3); 1-hop kinetic/dynamic -> ASYNC_T2_PRELOAD (4)
        (check (ewm.oeh-ontology-residency-action #f 0 0 #f #f 0 16384 4096) => 3)
        (check (ewm.oeh-ontology-residency-action #f 1 1 #f #f 0 16384 4096) => 4)
        (check (ewm.oeh-ontology-residency-action #f 2 1 #f #f 0 16384 4096) => 4)))

    (test-case "OEH-3: Prefill-Squatter Elimination & Zero-NVMe Tier-2 GPU Blit Dominance"
      ;; QSBR / Base-Core / Pinned -> strictly BYPASS_T2 (0)
      (check (ewm.oeh-continuous-hotreload-decision #t #f #f #t #t 5 2 10 10 5 1 2) => 0)
      (check (ewm.oeh-continuous-hotreload-decision #f #f #f #t #t 1 2 10 10 5 1 2) => 0)
      (check (ewm.oeh-continuous-hotreload-decision #f #f #f #t #t 5 2 11 10 5 1 2) => 0)
      ;; Prefill never evicts decode-warm slot
      (check (ewm.oeh-continuous-hotreload-decision #f #t #t #t #t 5 2 10 10 50 1 2) => 0)
      ;; Decode immediately replaces prefill-only squatter (victim-dt=#f) at cand-hits=1;
      ;; selects 0-NVMe Tier-2 blit (2) when already staged in Tier-2, else NVMe load (1)!
      (check (ewm.oeh-continuous-hotreload-decision #f #f #f #f #t 5 2 10 10 1 12 4) => 2)
      (check (ewm.oeh-continuous-hotreload-decision #f #f #f #f #f 5 2 10 10 1 12 4) => 1))

    (test-case "OEH-4: Async Overlap Latency Hiding & Wave-Union Speculative Amortization"
      (check (< (ewm.oeh-effective-wave-latency-us 1200 1500) (+ 1200 1500)) => #t)
      (check (ewm.oeh-effective-wave-latency-us 1200 1500) => 1500)
      ;; Tier-2 ring hit -> 0 KiB NVMe read!
      (check (ewm.oeh-cold-nvme-kib-per-token 1 8 3148 #t) => 0)
      ;; B=4 speculative verify with U=12 unique cold experts vs B*K=32 -> 2.67x less NVMe/token!
      (check (< (ewm.oeh-cold-nvme-kib-per-token 4 12 3148 #f)
                (ewm.oeh-cold-nvme-kib-per-token 1 8 3148 #f)) => #t))

    (test-case "Surge accessors fail closed on inactive slab and contract cleanly under pressure"
      (check (lumi-nocache-slab-lookup-surge-slot #f 0 0) => -1)
      (check (lumi-nocache-slab-surge-live-at #f 0) => 0)
      (check (lumi-nocache-slab-surge-live-count #f) => 0))))
