;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Host Live Decode Cascade Benchmark (`benchmarks/spec-cascade-neon-ngram-and-stop-tail-bench.ss`):
;;;   1. `O(1)` `gen-ids-hit-stop-tail?` vs `O(N^2)` full-history
;;;      `(find-earliest-stop-index (decode-token-list tok (reverse gen-ids)) stops)`
;;;      over `256`, `512`, and `900`-token decode streams with `4` stop sequences.
;;;   2. Live wait-free seqlock cross-request memo graft + wave chaining.

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/speculative-plane/spec-wave-cascade)

(export main)

(def (%now-us) (* (fl/ (real-time) 1.0) 1000000.0))

(def (%fmt1 x)
  (let ((n (inexact->exact (round (* x 10.0)))))
    (string-append (number->string (quotient n 10)) "." (number->string (abs (remainder n 10))))))

(def (%legacy-stop-hit? tok gen-rev stops)
  (and (find-earliest-stop-index (decode-token-list tok (reverse gen-rev)) stops) #t))

(def (%bench-stop-stream tok n-toks)
  (let* ((stops (list "\n```" "<|im_end|>" "</tool_call>" "\nUser:"))
         (toks (let lp ((i 0) (acc '()))
                 (if (fx>= i n-toks) acc
                   (lp (fx+ i 1) (cons (+ 33 (modulo (* i 17) 80)) acc)))))
         (toks-vec (list->vector (reverse toks))))
    ;; Verify 100% step-by-step parity first
    (let ((ok?
           (let lp ((i 0) (rev '()))
             (if (fx>= i n-toks) #t
               (let ((nr (cons (vector-ref toks-vec i) rev)))
                 (if (eq? (%legacy-stop-hit? tok nr stops)
                          (gen-ids-hit-stop-tail? tok nr stops))
                   (lp (fx+ i 1) nr)
                   #f))))))
      (let* ((st0 (##process-statistics))
             (gc0 (inexact->exact (f64vector-ref st0 6)))
             (t0 (%now-us))
             (_ (let lp ((i 0) (rev '()))
                  (when (fx< i n-toks)
                    (let ((nr (cons (vector-ref toks-vec i) rev)))
                      (%legacy-stop-hit? tok nr stops)
                      (lp (fx+ i 1) nr)))))
             (dt-old (- (%now-us) t0))
             (st1 (##process-statistics))
             (gc1 (inexact->exact (f64vector-ref st1 6)))
             (t1 (%now-us))
             (_ (let lp ((i 0) (rev '()))
                  (when (fx< i n-toks)
                    (let ((nr (cons (vector-ref toks-vec i) rev)))
                      (gen-ids-hit-stop-tail? tok nr stops)
                      (lp (fx+ i 1) nr)))))
             (dt-new (- (%now-us) t1))
             (st2 (##process-statistics))
             (gc2 (inexact->exact (f64vector-ref st2 6))))
        (displayln "STOP_TAIL_STREAM N=" n-toks " exact=" ok?
                   " | legacy_O(N2)=" (%fmt1 dt-old) "us(gc=" (fx- gc1 gc0) ")"
                   " | tail_window=" (%fmt1 dt-new) "us(gc=" (fx- gc2 gc1) ")"
                   " | speedup=" (%fmt1 (/ dt-old dt-new)) "x")))))

(def (main)
  (let ((tok (c-kont-tok-create-synthetic-bpe)))
    (%bench-stop-stream tok 256)
    (%bench-stop-stream tok 512)
    (%bench-stop-stream tok 900)
    (c-kont-tok-destroy tok)))
