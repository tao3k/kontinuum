;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT & Regression Suite: Worktree-Invariant Model Identity Digest,
;;; Fail-Closed Sediment Admissibility, Zero-Hole B=1 MTP KV Pre-Sync,
;;; and Linear-Chain PLE Read-Only GDN Admission
;;; (`SchemeParallelPillarsSafety.lean` Theorems 22-26).

(import :std/test
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
        :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver)

(export overram-nd11-mtp-ro-gdn-closure-pbt-test)

(def overram-nd11-mtp-ro-gdn-closure-pbt-test
  (test-suite "Over-RAM Worktree-Invariant Sediment, Zero-Hole B=1 MTP Pre-Sync & Linear PLE RO-GDN (Theorems 22-26)"

    (test-case "1. Theorem 22: expert-model-identity-digest is invariant across worktree prefixes and rel/abs paths"
      (let* ((d-rel  (expert-model-identity-digest "models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-wt1  (expert-model-identity-digest "/tmp/wt-alpha/.cache/models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-wt2  (expert-model-identity-digest "/Users/dev/wt-beta/.cache/models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-diff (expert-model-identity-digest "/tmp/wt-alpha/.cache/models/Gemma-4-26B-Q4_0.gguf")))
        (check (= d-rel d-wt1) => #t)
        (check (= d-wt1 d-wt2) => #t)
        (check (= d-wt1 d-diff) => #f)
        (check (not (= d-wt1 0)) => #t)))

    (test-case "2. Theorem 23: digest-admissible sediment check breaks stale-file 0-calib double-deadlock"
      (let* ((tmp-dir "/tmp/kont-sediment-adm-test")
             (sed-p   (string-append tmp-dir "/nd11-test.sexp"))
             (stale-d 1111111111111111)
             (live-d  (expert-model-identity-digest "/tmp/any-wt/TestModel-Q4.gguf"))
             (pay     (list (list (list (cons 0 10) (cons 1 8)) (list (cons 2 9))))))
        (check (expert-sediment-save! sed-p stale-d 2 16 #t 0 0 0 pay) => #t)
        ;; Stale legacy digest file exists on disk, yet MUST fail admissibility -> triggers bounded calibration (> 0)!
        (check (host-storage-file-exists? sed-p) => #t)
        (let* ((adm-stale? (expert-sediment-file-admissible? sed-p live-d 2 16 #t))
               (cal-stale  (silence-warm-overram-calib-tokens adm-stale? 0 64)))
          (check adm-stale? => #f)
          (check (and (fx>= cal-stale 1) (fx<= cal-stale 8)) => #t))
        ;; Re-saved with canonical worktree-invariant digest -> admissible across any worktree, 0 cold calib!
        (check (expert-sediment-save! sed-p live-d 2 16 #t 0 0 0 pay) => #t)
        (let* ((adm-live? (expert-sediment-file-admissible?
                            sed-p (expert-model-identity-digest "/other/worktree/TestModel-Q4.gguf") 2 16 #t))
               (cal-live  (silence-warm-overram-calib-tokens adm-live? 0 64)))
          (check adm-live? => #t)
          (check cal-live => 0))))

    (test-case "3. Theorem 24: mtp-b1-presync-required? preserves inductive base-pos + 1 == main-pos across B=1 waves"
      ;; Aligned state before Wave 0 (main-pos=24, base-pos=23, dr=0) -> pre-sync required!
      (check (mtp-kv-aligned? 23 24) => #t)
      (check (mtp-b1-presync-required? 23 24 0 4096) => #t)
      ;; After pre-sync (base-pos -> 24) + B=1 target wave (main-pos -> 25), alignment holds inductively!
      (check (mtp-kv-aligned? 24 25) => #t)
      ;; On any speculative MTP wave (dr > 0), pre-sync MUST be #f (zero duplicate KV writes!)
      (check (mtp-b1-presync-required? 24 25 1 4096) => #f)
      (check (mtp-b1-presync-required? 24 25 3 4096) => #f)
      ;; On desynced state (base-pos=23, main-pos=25) or near max-seq, fails closed cleanly!
      (check (mtp-b1-presync-required? 23 25 0 4096) => #f)
      (check (mtp-b1-presync-required? 4094 4095 0 4096) => #f)
      ;; Planner b1-presync hook fires cleanly and releases without error
      (let* ((p (create-jacobi-lookahead-planner 0 0))
             (seen '()))
        (check (jacobi-planner-set-b1-presync-fn! p (lambda (tk) (set! seen (cons tk seen)))) => #t)
        (jacobi-planner-sync-b1-pre! p 42)
        (jacobi-planner-sync-b1-pre! p 99)
        (check (reverse seen) => '(42 99))))

    (test-case "4. Theorem 25: jacobi-ro-gdn-linear-ple-admissible? unlocks linear B=2..8 on PLE while blocking trees"
      ;; Qwen4-35B-A3B: has-rec=#t, has-ple=#t, linear chain (is-tree=#f) for B in 2..8 -> ADMITTED!
      (do ((b 2 (fx+ b 1))) ((fx> b 8))
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #t #f) => #t)
        ;; Branching trees on PLE MUST stay strictly forbidden!
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #t #t) => #f)
        ;; Non-PLE recurrent models allow both linear and branching trees
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #f #t) => #t))
      ;; B=1 and B>8 and non-recurrent stay #f
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 1 #t #f) => #f)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 9 #t #f) => #f)
      (check (jacobi-ro-gdn-linear-ple-admissible? #f 2 #f #f) => #f))))
