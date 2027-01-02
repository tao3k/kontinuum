;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite: Dyadic AMX Router Projection Alignment (`B >= 5`)
;;; and Batched Certified Super32 Short-Context Pre-Submit Envelope-Sync Gate
;;; (`DyadicRouterAndBatchedSuper32EnvSyncLaw.lean`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler)

(export dyadic-router-and-batched-super32-env-sync-pbt-test)

(def dyadic-router-and-batched-super32-env-sync-pbt-test
  (test-suite "Dyadic AMX Router Alignment & Batched Super32 Env-Sync Gate PBT"
    (test-case "1. Dyadic batch-class invariance of AMX router projection admission"
      (for-each
        (lambda (H)
          (for-each (lambda (B) (check (router-proj-amx-admissible? B H) => #f)) '(0 1 2 3 4))
          (for-each (lambda (B) (check (router-proj-amx-admissible? B H) => #t)) '(5 6 7 8 9 12 16 24 32))
          ;; Every pair sharing a dyadic batch class must agree identically
          (do ((b1 1 (fx+ b1 1))) ((fx> b1 32))
            (do ((b2 1 (fx+ b2 1))) ((fx> b2 32))
              (when (fx= (dyadic-batch-class b1) (dyadic-batch-class b2))
                (check (router-proj-amx-admissible? b1 H)
                       => (router-proj-amx-admissible? b2 H))))))
        '(2048 2816 4096))
      (check (router-proj-amx-admissible? 8 0) => #f)
      (check (router-proj-amx-admissible? 8 2800) => #f))

    (test-case "2. Batched Certified Super32 pre-submit env-sync gate blocks short drains"
      ;; B >= 2 with pos0 + B < 1024 strictly rejects pre-submit env-sync
      (for-each
        (lambda (B)
          (for-each
            (lambda (pos0)
              (let ((hist-end (fxarithmetic-shift-left (fxarithmetic-shift-right pos0 5) 5)))
                (check (batched-certified-super32-env-sync-admissible?
                         #t 5 hist-end B pos0 2 2 #t)
                       => (fx>= (fx+ pos0 B) 1024))))
            '(384 512 768 960 1008 1016 1024 1536 2048)))
        '(2 4 8 16))
      ;; B = 1 linear waves retain full env-sync admission for hist-blks > sink + local + 2
      (check (batched-certified-super32-env-sync-admissible? #t 5 384 1 384 2 2 #t) => #t)
      (check (batched-certified-super32-env-sync-admissible? #t 5 224 1 224 2 2 #t) => #t)
      (check (batched-certified-super32-env-sync-admissible? #t 5 192 1 192 2 2 #t) => #f)
      ;; Fail-closed guards
      (check (batched-certified-super32-env-sync-admissible? #f 5 1536 8 1536 2 2 #t) => #f)
      (check (batched-certified-super32-env-sync-admissible? #t 0 1536 8 1536 2 2 #t) => #f)
      (check (batched-certified-super32-env-sync-admissible? #t 5 0    8 1536 2 2 #t) => #f)
      (check (batched-certified-super32-env-sync-admissible? #t 5 1536 8 1536 2 2 #f) => #f))))
