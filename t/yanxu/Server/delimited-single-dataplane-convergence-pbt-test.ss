;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Verification Suite for Delimited-Continuation Single-Dataplane Convergence:
;;;   1. Concurrent Multi-Actor SRFI-226 `with-token-stream-handler` Isolation (`DC-1`):
;;;      Two concurrent Actors sharing one `DelimitedTokenStreamer.` emit interleaved
;;;      tokens; Actor A aborts early via `abort-current-continuation` while Actor B
;;;      completes cleanly with 0 cross-actor piece bleed and 0 sibling unwind.
;;;   2. Fail-Closed `64 MiB` GGUF Reference-Oracle Size Fence (`DC-3`):
;;;      `model-formats-gguf-reference-admissible?` rejects `0` and `> 64 MiB`, and
;;;      `model-load` fails closed (`#f`) on real multi-GB `.cache/models/openjev-4b`
;;;      GGUF instead of silently returning unhydrated synthetic weights.
;;;   3. Reference-Oracle `F16` KV Coherence (`DC-4`):
;;;      Default `kv-dtype = +dtype-f16+` (e.g. non-`F32` `weight-dtype`) executes
;;;      cleanly on `metal-resident-exec-whole-model-1cb!` without accidental fallback.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-arena-destroy!
                 emmu-seq-create emmu-seq-release-all!)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming
                 make-delimited-token-streamer
                 with-token-stream-handler
                 idwr-eff-emit-piece!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-formats
                 +gguf-reference-max-bytes+
                 model-formats-gguf-reference-admissible?
                 model-load)
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create model-destroy! model-set-prop!
                 model-kv-dtype model-kv-block-bytes)
        (only-in :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
                 +dtype-f16+ +dtype-q4-0+)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 engine-create engine-destroy! engine-batch-exec!
                 batch-ctx-create batch-ctx-destroy!
                 batch-reset! batch-push-unmasked!
                 metal-available
                 metal-resident-telemetry-reset!
                 metal-resident-telemetry-snapshot))

(export delimited-single-dataplane-convergence-pbt-test)

(def (%tsnap k)
  (let ((p (assq k (metal-resident-telemetry-snapshot))))
    (if p (cdr p) 0)))

(def delimited-single-dataplane-convergence-pbt-test
  (test-suite "Delimited-Continuation Single-Dataplane Convergence PBTs"

    (test-case "DC-1: concurrent multi-Actor SRFI-226 with-token-stream-handler isolation & early abort"
      (let* ((shared-streamer (make-delimited-token-streamer))
             (a-pieces (make-atomic-box '()))
             (b-pieces (make-atomic-box '()))
             (a-done   (make-atomic-box #f))
             (b-done   (make-atomic-box #f))
             (th-a
               (spawn
                 (lambda ()
                   (let ((res
                           (with-token-stream-handler
                             shared-streamer
                             (lambda (_s _t pc)
                               (let ((cur (atomic-box-ref a-pieces)))
                                 (atomic-box-set! a-pieces (cons pc cur))))
                             (lambda (step _t _pc) (fx>= step 4))
                             (lambda ()
                               (let lp ((i 0))
                                 (when (fx< i 20)
                                   (idwr-eff-emit-piece! shared-streamer i (fx+ 100 i)
                                                         (string-append "A:" (number->string i)))
                                   (thread-yield!)
                                   (lp (fx+ i 1))))
                               'actor-a-unreachable))))
                     (atomic-box-set! a-done res)))))
             (th-b
               (spawn
                 (lambda ()
                   (let ((res
                           (with-token-stream-handler
                             shared-streamer
                             (lambda (_s _t pc)
                               (let ((cur (atomic-box-ref b-pieces)))
                                 (atomic-box-set! b-pieces (cons pc cur))))
                             (lambda (_s _t _pc) #f)
                             (lambda ()
                               (let lp ((i 0))
                                 (when (fx< i 16)
                                   (idwr-eff-emit-piece! shared-streamer i (fx+ 200 i)
                                                         (string-append "B:" (number->string i)))
                                   (thread-yield!)
                                   (lp (fx+ i 1))))
                               'actor-b-complete))))
                     (atomic-box-set! b-done res))))))
        (thread-join! th-a)
        (thread-join! th-b)
        (let ((ra (atomic-box-ref a-done))
              (rb (atomic-box-ref b-done))
              (pa (reverse (atomic-box-ref a-pieces)))
              (pb (reverse (atomic-box-ref b-pieces))))
          ;; Actor A aborted cleanly at step 4 (5 pieces: 0..4), zero B pieces leaked into A.
          (check (cdr (assq 'stopped-early ra)) => #t)
          (check (cdr (assq 'pieces-emitted ra)) => 5)
          (check (length pa) => 5)
          (check (andmap (lambda (s) (string-prefix? "A:" s)) pa) => #t)
          ;; Actor B ran uninterrupted to completion (16 pieces: 0..15), zero A pieces leaked into B.
          (check (cdr (assq 'stopped-early rb)) => #f)
          (check (cdr (assq 'value rb)) => 'actor-b-complete)
          (check (cdr (assq 'pieces-emitted rb)) => 16)
          (check (length pb) => 16)
          (check (andmap (lambda (s) (string-prefix? "B:" s)) pb) => #t))))

    (test-case "DC-3: fail-closed >64 MiB GGUF reference-oracle size fence"
      (check (model-formats-gguf-reference-admissible? 0) => #f)
      (check (model-formats-gguf-reference-admissible? -1) => #f)
      (check (model-formats-gguf-reference-admissible? +gguf-reference-max-bytes+) => #t)
      (check (model-formats-gguf-reference-admissible? (+ +gguf-reference-max-bytes+ 1)) => #f)
      ;; Real multi-GB local checkpoint MUST fail closed in `model-load` (never return synthetic weights!).
      (let ((real-gguf ".cache/models/openjev-4b/backbone-q4_0.gguf"))
        (when (file-exists? real-gguf)
          (check (model-load real-gguf "gguf" "q4_0" 16) => #f))))

    (test-case "DC-4: reference-oracle whole-model 1-CB admits default F16 KV dtype on Metal"
      (when (= (metal-available) 1)
        (let* ((m (model-create 2 256 4 2 512 512 16 1337))
               (_ (model-set-prop! m 'weight-dtype +dtype-q4-0+))
               (kvdt (model-kv-dtype m))
               (arena (emmu-arena-create 16 (model-kv-block-bytes m)))
               (eng (engine-create "metal" m arena 8 64))
               (bc (batch-ctx-create m 8 64))
               (seq (emmu-seq-create arena 64)))
          (try
            (check kvdt => +dtype-f16+)
            (metal-resident-telemetry-reset!)
            (batch-reset! bc)
            (batch-push-unmasked! bc seq 0 7)
            (check (engine-batch-exec! eng bc 1 1) => 1)
            (check (>= (%tsnap 'whole_model_1cb_waves) 1) => #t)
            (finally
              (emmu-seq-release-all! seq)
              (batch-ctx-destroy! bc)
              (engine-destroy! eng)
              (emmu-arena-destroy! arena)
              (model-destroy! m))))))))
