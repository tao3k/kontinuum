;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Conformance Oracle for Native POO Wave Layer Residency Cache &
;;; Single-Writer N:M Green-Thread Layer-Pipelined Pre-Advisor Actor
;;; (`runtime/wavefront/layer-residency-pipeline.ss`).
;;;
;;; Verifies:
;;;   1. POO lazy slot evaluation & native O(1) hash memoization (`PL-1`).
;;;   2. Selective per-layer epoch invalidation preserving `nLayers - 1` untouched
;;;      layers' memoized caches intact (`PL-2`).
;;;   3. N:M green-thread latest-wins atomic pre-advisor Actor executes overlapped
;;;      work off the main thread, coalesces superseded epochs (`PL-4`), keeps
;;;      single-writer VM-map safety (`max-concurrent == 1`), and closes drain-safely.

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/layer-residency-pipeline)

(export layer-residency-pipeline-pbt-test)

(def layer-residency-pipeline-pbt-test
  (test-suite "POO Wave Layer Residency Cache & Green-Thread Layer Prefetch Actor PBT"

    (test-case "PL-1: Native POO lazy slot evaluation & hash-table memoization"
      (let* ((p (make-wave-layer-residency 0 256 128 96 16 8 589824 589824 589824 #f 4)))
        (check (.@ p inner-copy-stripes) => 1)
        (check (.@ p adaptive-copy-workers) => 8)
        (check (.@ p warm-ratio-bp) => 3750)
        (check (.@ p hot-tier-saturated?) => #f)
        (check (.@ p prefetch-admissible?) => #t))
      ;; When evict-cold? = #t (CE-8), adaptive-copy-workers clamps to 1
      (let ((p-ev (make-wave-layer-residency 1 256 128 96 16 8 589824 589824 589824 #t 4)))
        (check (.@ p-ev adaptive-copy-workers) => 1))
      ;; When Tier-1 hot tier is saturated (`live-hot == n-experts`), prefetch-admissible? is #f
      (let ((p-sat (make-wave-layer-residency 2 128 128 128 16 8 589824 0 589824 #f 4)))
        (check (.@ p-sat hot-tier-saturated?) => #t)
        (check (.@ p-sat prefetch-admissible?) => #f)))

    (test-case "PL-2: Selective per-layer epoch invalidation preserves N-1 untouched layers"
      (let* ((cache (wave-layer-residency-cache-create 4))
             (build-cnt (make-vector 4 0))
             (mk (lambda (li)
                   (lambda ()
                     (vector-set! build-cnt li (fx+ (vector-ref build-cnt li) 1))
                     (make-wave-layer-residency li 256 128 64 16 8 589824 589824 589824 #t 2)))))
        ;; First read populates all 4 layers once
        (do ((li 0 (fx+ li 1))) ((fx>= li 4))
          (let ((p (wave-layer-residency-cache-ref! cache li (mk li))))
            (check (.@ p layer-idx) => li)))
        ;; Second steady-state pass: 100% O(1) hits, 0 rebuilds
        (do ((li 0 (fx+ li 1))) ((fx>= li 4))
          (wave-layer-residency-cache-ref! cache li (mk li)))
        (check (vector-ref build-cnt 0) => 1)
        (check (vector-ref build-cnt 1) => 1)
        (check (vector-ref build-cnt 2) => 1)
        (check (vector-ref build-cnt 3) => 1)
        ;; Mutate ONLY layer 2: layers 0, 1, 3 stay cached; ONLY layer 2 rebuilds
        (wave-layer-residency-cache-invalidate-layer! cache 2)
        (do ((li 0 (fx+ li 1))) ((fx>= li 4))
          (wave-layer-residency-cache-ref! cache li (mk li)))
        (check (vector-ref build-cnt 0) => 1)
        (check (vector-ref build-cnt 1) => 1)
        (check (vector-ref build-cnt 2) => 2)
        (check (vector-ref build-cnt 3) => 1)
        (let ((st (wave-layer-residency-cache-stats cache)))
          (check (cdr (assq 'layer-proto-hits st)) => 7)
          (check (cdr (assq 'layer-proto-evals st)) => 5))))

    (test-case "PL-3/PL-4: Single-writer green-thread latest-wins Actor overlap & drain-safe close"
      (let* ((actor (layer-prefetch-actor-create))
             (active (make-atomic-fxbox 0))
             (max-active (make-atomic-fxbox 0))
             (done (make-completion 'test-prefetch-done))
             (ran-last? (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            ;; Burst-publish 5 updates: latest-wins coalesces superseded epochs; final runs once
            (do ((i 0 (fx+ i 1))) ((fx>= i 4))
              (check (layer-prefetch-actor-publish!
                       actor
                       (lambda ()
                         (let ((cur (fx+ (atomic-fxbox-fetch-add! active 1 (memory-order acquire-release)) 1)))
                           (when (fx> cur (atomic-fxbox-ref max-active (memory-order acquire)))
                             (atomic-fxbox-set! max-active cur (memory-order release)))
                           (atomic-fxbox-fetch-sub! active 1 (memory-order acquire-release)))))
                     => #t))
            (check (layer-prefetch-actor-publish!
                     actor
                     (lambda ()
                       (let ((cur (fx+ (atomic-fxbox-fetch-add! active 1 (memory-order acquire-release)) 1)))
                         (when (fx> cur (atomic-fxbox-ref max-active (memory-order acquire)))
                           (atomic-fxbox-set! max-active cur (memory-order release)))
                         (atomic-fxbox-set! ran-last? 1 (memory-order release))
                         (atomic-fxbox-fetch-sub! active 1 (memory-order acquire-release))
                         (completion-try-post! done #t))))
                   => #t)
            (completion-wait! done)
            (check (atomic-fxbox-ref ran-last? (memory-order acquire)) => 1)
            (check (fx<= (atomic-fxbox-ref max-active (memory-order acquire)) 1) => #t)
            (let ((st (layer-prefetch-actor-stats actor)))
              (check (cdr (assq 'prefetch-actor-published st)) => 5)
              (check (fx>= (cdr (assq 'prefetch-actor-executed st)) 1) => #t)
              (check (cdr (assq 'prefetch-actor-errors st)) => 0))
            ;; PL-5 lossless cold-mmap eviction queue: every enqueued batch executes strictly once
            (let ((ev-cnt (make-atomic-fxbox 0)))
              (do ((j 0 (fx+ j 1))) ((fx>= j 6))
                (check (layer-prefetch-actor-enqueue-evict!
                         actor
                         (lambda ()
                           (atomic-fxbox-fetch-add! ev-cnt 1 (memory-order acquire-release))
                           (void)))
                       => #t))
              (layer-prefetch-actor-drain-evicts! actor)
              (check (atomic-fxbox-ref ev-cnt (memory-order acquire)) => 6)
              (check (fx>= (cdr (assq 'prefetch-actor-evicts (layer-prefetch-actor-stats actor))) 6) => #t)))
          (layer-prefetch-actor-close! actor))
        ;; Post-close publish & evict fail closed (#f)
        (check (layer-prefetch-actor-publish! actor (lambda () (void))) => #f)
        (check (layer-prefetch-actor-enqueue-evict! actor (lambda () (void))) => #f)))))
