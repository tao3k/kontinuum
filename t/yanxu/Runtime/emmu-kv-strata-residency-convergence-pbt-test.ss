;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU-KV Sparse MoE Strata Residency Convergence &
;;; Actor-Fanout Coherency Verification Suite (`(emmu-kv +strata-residency)`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/types
        :tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/interface
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/interface Feature)
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache)

(export emmu-kv-strata-residency-core-spec-test
        emmu-kv-strata-residency-convergence-pbt-test)

(define-algorithm-spec EmmuKvStrataResidencySpec. [AlgorithmVerificationSpec.]
  (engine: EmmuKvStrataResidencyEngine.)
  (feature: 'emmu-kv-strata-residency)
  (properties
    (property "strata-spec-window-rejects-negative-and-obeys-breakeven"
      (spec)
      (trials: 240)
      (seed: 9701)
      ((u-uniq   (gen-fixnum-range -8 32))
       (accepted (gen-fixnum-range -2 8))
       (k-active (gen-fixnum-range -2 8))
       (b-shared (gen-fixnum-range -64 2048))
       (b-expert (gen-fixnum-range -64 1024))
       (b-draft  (gen-fixnum-range -64 512)))
      (let ((adm (moe-spec-window-admissible? u-uniq accepted k-active b-shared b-expert b-draft))
            (expected (and (>= u-uniq 0)
                           (> accepted 0)
                           (>= k-active 0)
                           (>= b-shared 0)
                           (>= b-expert 0)
                           (>= b-draft 0)
                           (< (+ b-shared (* u-uniq b-expert) b-draft)
                              (* accepted (+ b-shared (* k-active b-expert)))))))
        (eq? adm expected)))
    (property "strata-receipt-pin-unpin-conserves-pins-and-capacity"
      (spec)
      (trials: 180)
      (seed: 9702)
      ((ne (gen-fixnum-range 4 16))
       (hc (gen-fixnum-range 1 8))
       (e0 (gen-fixnum-range 0 15))
       (e1 (gen-fixnum-range 0 15)))
      (let* ((eb   4096)
             (tbl  (create-moe-strata-table 1 ne eb (* hc eb) (* ne eb)))
             (req  (vector (modulo e0 ne) (modulo e1 ne)))
             (rec  (moe-strata-pin-lookahead-receipt! tbl 0 req))
             (st1  (moe-strata-stats tbl))
             (h1   (hash-ref st1 "hot_count"))
             (p1   (hash-ref st1 "pinned_hot")))
        (moe-strata-unpin-receipt! tbl 0 rec)
        (let* ((st2 (moe-strata-stats tbl))
               (p2  (hash-ref st2 "pinned_hot")))
          (and (<= h1 hc)
               (>= p1 0)
               (<= p1 h1)
               (= p2 0))))))
  (complexity
    (complexity-law "strata-pin-unpin-and-spec-gate-are-O1"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((tbl (create-moe-strata-table 1 n 4096 (* n 4096) (* n 4096)))
              (ev  (vector 0 1)))
          (cons tbl ev)))
      (op: (ctx _n)
        (let ((tbl (car ctx))
              (ev  (cdr ctx)))
          (let lp ((i 0))
            (when (fx< i 64)
              (let ((rec (moe-strata-pin-lookahead-receipt! tbl 0 ev)))
                (moe-strata-unpin-receipt! tbl 0 rec))
              (lp (fx+ i 1))))))
      (samples: 5)
      (max-slope: 0.40)))
  (benchmarks
    (benchmark "strata-coalesce-and-receipt-hot-path"
      (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let ((tbl (create-moe-strata-table 2 16 4096 (* 16 4096) (* 16 4096)))
              (sc  (make-moe-strata-coalesce-scratch-for 16))
              (ids (vector 1 4 2 4 1 7 2 4)))
          (vector tbl sc ids)))
      (op: (st)
        (let ((tbl (vector-ref st 0))
              (sc  (vector-ref st 1))
              (ids (vector-ref st 2)))
          (moe-strata-coalesce-routes-into! tbl sc ids 4 2))))))

(define-algorithm-test-suite emmu-kv-strata-residency-core-spec-test
  "EMMU-KV Strata Residency Convergence Core Spec (PBT + O(1) + Bench)"
  EmmuKvStrataResidencySpec.)

(def emmu-kv-strata-residency-convergence-pbt-test
  (test-suite "Single-Authority EMMU-KV Strata Residency Convergence & Coherency"
    (test-case "Yuanxu Feature (emmu-kv +strata-residency) contract and CLOS-MOP specialization"
      (let* ((base   (.o (tag := 'emmu-kv-base)))
             (scoped (EnableEmmuKvStrataResidency base))
             (exp    (.@ scoped strata-residency)))
        (check (element? EmmuKvStrataResidencyFeatureContract scoped) => #t)
        (check (eq? (.@ exp strata-engine) EmmuKvStrataResidencyEngine.) => #t)
        (check (eq? (.@ exp pin-lookahead-receipt!) moe-strata-pin-lookahead-receipt!) => #t)
        (check (eq? (.@ Feature contract) EmmuKvStrataResidencyFeatureContract) => #t)
        (check (engine-contract-admissible?
                 EmmuKvStrataResidencyEngine.
                 '((n-layers . 4) (n-experts . 16) (table-open? . #t) (caller-owned-receipts? . #t)))
               => #t)
        (check (engine-contract-admissible?
                 EmmuKvStrataResidencyEngine.
                 '((n-layers . 4) (n-experts . 16) (table-open? . #f) (caller-owned-receipts? . #t)))
               => #f)
        (let ((caps (engine-capabilities EmmuKvStrataResidencyEngine.))
              (cold (engine-specialize EmmuKvStrataResidencyEngine. ColdNoveltyServingRegime.))
              (rec  (engine-specialize EmmuKvStrataResidencyEngine. RecurrentBarrierServingRegime.)))
          (check (and (memq 'caller-owned-pin-receipts caps) #t) => #t)
          (check (and (memq 'lazy-overclock-gpu-fence-coupling caps) #t) => #t)
          (check (cdr (assq 'tri-domain-qsbr? cold)) => #t)
          (check (cdr (assq 'strategy rec)) => 'gpu-fence-coupled-strata-residency))))

    (test-case "Caller-owned pin receipts prevent cross-wave pin theft under hot capacity saturation"
      (let* ((eb  4096)
             (tbl (create-moe-strata-table 1 4 eb (* 2 eb) (* 2 eb)))
             ;; Wave A fills the entire hot capacity with experts 0 and 1.
             (rec-a (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 1)))
             ;; Wave B attempts to pin experts 0 and 2: expert 0 is already HOT (pins -> 2),
             ;; expert 2 cannot reserve HOT (slots 0 & 1 are pinned -> fails cleanly).
             (rec-b (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 2)))
             ;; Wave C tries to pin expert 3 alone -> fails cleanly, empty receipt!
             (rec-c (moe-strata-pin-lookahead-receipt! tbl 0 (vector 3))))
        (check (vector-length rec-a) => 2)
        (check rec-b => #(0))
        (check rec-c => #())
        ;; Wave C unpinning its empty receipt cannot disturb Wave A or Wave B.
        (moe-strata-unpin-receipt! tbl 0 rec-c)
        ;; Wave B unpinning its receipt releases only its own pin on slot 0.
        (moe-strata-unpin-receipt! tbl 0 rec-b)
        (let ((st-mid (moe-strata-stats tbl)))
          (check (hash-ref st-mid "hot_count") => 2)
          (check (hash-ref st-mid "pinned_hot") => 2))
        ;; Wave A finishes and drains both slots cleanly to 0 pinned.
        (moe-strata-unpin-receipt! tbl 0 rec-a)
        (let ((st-end (moe-strata-stats tbl)))
          (check (hash-ref st-end "pinned_hot") => 0))))

    (test-case "Coupled lazy-overclock GPU fence blocks premature hot eviction and idle reclaim"
      (let* ((eb  4096)
             (oc  (lazy-overclock-create 1 4 eb (* 4 eb) eb (* 3 eb)))
             (tbl (create-moe-strata-table 1 4 eb (* 2 eb) (* 2 eb))))
        (moe-strata-bind-overclock-ctx! tbl oc)
        (moe-strata-set-quiescent-epochs! tbl 100 100)
        ;; Overclock GPU fence starts at 0 -> strictly blocks evicting epoch >= 1!
        (check (lazy-overclock-gpu-fence-epoch oc) => 0)
        (let ((rec (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 1))))
          (check (vector-length rec) => 2)
          (moe-strata-unpin-receipt! tbl 0 rec))
        ;; Both slots are unpinned, but overclock GPU fence = 0 <= slot epoch -> fenced!
        (check (moe-strata-reclaim-unpinned! tbl) => 0)
        (check (moe-strata-pin-lookahead-receipt! tbl 0 (vector 2)) => #())
        (let ((st-fenced (moe-strata-stats tbl)))
          (check (hash-ref st-fenced "overclock_bound") => #t)
          (check (hash-ref st-fenced "gpu_fence_epoch") => 0)
          (check (> (hash-ref st-fenced "reclaim_skipped_fence") 0) => #t))
        ;; Advance overclock GPU fence past current epoch -> hot eviction and reclaim succeed!
        (lazy-overclock-with-lock oc
          (lambda ()
            (lazy-overclock-ctx-gpu-fence-epoch-set! oc 50)))
        (check (lazy-overclock-gpu-fence-epoch oc) => 50)
        (let ((rec2 (moe-strata-pin-lookahead-receipt! tbl 0 (vector 2))))
          (check rec2 => #(2))
          (moe-strata-unpin-receipt! tbl 0 rec2))
        (check (> (moe-strata-reclaim-unpinned! tbl) 0) => #t)
        (lazy-overclock-destroy! oc)))

    (test-case "Exact-once close fence rejects post-close pins while allowing in-flight receipt drain"
      (let* ((eb  4096)
             (tbl (create-moe-strata-table 1 4 eb (* 4 eb) (* 4 eb)))
             (rec (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 1))))
        (check (moe-strata-closed? tbl) => #f)
        (check (moe-strata-close! tbl) => #t)
        (check (moe-strata-close! tbl) => #f)
        (check (moe-strata-closed? tbl) => #t)
        ;; Post-close pins and wave records fail closed.
        (check (moe-strata-pin-lookahead! tbl 0 (vector 2 3)) => 0)
        (check (moe-strata-pin-lookahead-receipt! tbl 0 (vector 2 3)) => #())
        (let-values (((h s) (moe-strata-record-wave! tbl 0 (vector 0 1))))
          (check h => 0)
          (check s => 0))
        ;; Existing in-flight receipt drains cleanly after close.
        (moe-strata-unpin-receipt! tbl 0 rec)
        (check (hash-ref (moe-strata-stats tbl) "pinned_hot") => 0)
        (check (hash-ref (moe-strata-stats tbl) "closed") => #t)))

    (test-case "Actor-Fanout 4-thread concurrent receipt pin/unpin and exact-once close stress"
      (let* ((eb      4096)
             (tbl     (create-moe-strata-table 2 8 eb (* 8 eb) (* 8 eb)))
             (winners (make-atomic-fxbox 0))
             (threads
              (let mk ((tid 0) (acc '()))
                (if (fx>= tid 4)
                  acc
                  (mk (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let lp ((i 0))
                              (when (fx< i 120)
                                (let* ((layer (fxmodulo (fx+ tid i) 2))
                                       (e0    (fxmodulo (fx+ tid i) 8))
                                       (e1    (fxmodulo (fx+ tid i 3) 8))
                                       (rec   (moe-strata-pin-lookahead-receipt! tbl layer (vector e0 e1))))
                                  (moe-strata-record-wave! tbl layer rec)
                                  (moe-strata-unpin-receipt! tbl layer rec))
                                (lp (fx+ i 1))))
                            (when (moe-strata-close! tbl)
                              (atomic-fxbox-fetch-add! winners 1 (memory-order acquire-release)))))
                        acc))))))
        (for-each thread-join! threads)
        (let ((st (moe-strata-stats tbl)))
          (check (atomic-fxbox-ref winners (memory-order acquire)) => 1)
          (check (hash-ref st "closed") => #t)
          (check (hash-ref st "pinned_hot") => 0)
          (check (<= (hash-ref st "hot_count") 8) => #t)
          (check (<= (hash-ref st "warm_count") 8) => #t))))

    (test-case "Thin leaf server adapter lifecycle and actor integration"
      (let ((tbl (install-moe-strata-cache! 2 8 2 4096)))
        (check (moe-strata-table? tbl) => #t)
        (let ((rec (moe-strata-begin-wave! tbl 3)))
          (check (vector? rec) => #t)
          (check (> (vector-length rec) 0) => #t)
          (moe-strata-end-wave! tbl rec #f))
        (check (moe-strata-wave-step! 0 2) => #t)
        (let ((tel (moe-strata-telemetry)))
          (check (hash-ref tel "wired") => #t)
          (check (hash-ref tel "hot_path_wired") => #t))
        (check (shutdown-moe-strata-cache!) => 'stopped)
        (check (moe-strata-closed? tbl) => #t)))))
