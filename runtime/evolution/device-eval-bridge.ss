;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Runtime Hardware Bridge (`runtime/evolution/device-eval-bridge.ss`):
;;; Docks `Reasoning.evolution` (`reasoning/evolution/engine.ss`) onto live
;;; Apple Metal isolated OS-subprocess 0-ULP kernel qualification and PSO
;;; promotion/rollback C11 actuators.

(import (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-process-run-capture)
        :tao3k/kontinuum/reasoning/evolution/engine
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-build-runtime-subpath))

(export (import: :tao3k/kontinuum/reasoning/evolution/engine)
        run-isolated-metal-eval
        make-metal-evolution-hw-actuator
        make-runtime-evolution-engine)

;;; Zero-dependency parser for the flat JSON object emitted by
;;; `kontinuum-metal-eval-worker` on stdout (`{"k":v,...}`).
(def (%parse-flat-json-object (s : :string))
  (let ((n (string-length s))
        (ht (make-hash-table)))
    (def (skip-ws i)
      (if (and (fx< i n) (char-whitespace? (string-ref s i)))
        (skip-ws (fx+ i 1))
        i))
    (def (read-str i)
      (and (fx< i n) (char=? (string-ref s i) #\")
           (let lp ((j (fx+ i 1)) (chars '()))
             (cond
              ((fx>= j n) #f)
              ((char=? (string-ref s j) #\\)
               (if (fx< (fx+ j 1) n)
                 (lp (fx+ j 2) (cons (string-ref s (fx+ j 1)) chars))
                 #f))
              ((char=? (string-ref s j) #\")
               (cons (list->string (reverse chars)) (fx+ j 1)))
              (else (lp (fx+ j 1) (cons (string-ref s j) chars)))))))
    (def (read-val i)
      (let ((i (skip-ws i)))
        (cond
         ((fx>= i n) #f)
         ((char=? (string-ref s i) #\") (read-str i))
         (else
          (let lp ((j i))
            (if (and (fx< j n)
                     (not (memv (string-ref s j) '(#\, #\} #\space #\tab #\return #\newline))))
              (lp (fx+ j 1))
              (let ((tok (substring s i j)))
                (cond
                 ((string=? tok "true")  (cons #t j))
                 ((string=? tok "false") (cons #f j))
                 ((string=? tok "null")  (cons #f j))
                 (else
                  (let ((num (string->number tok)))
                    (if num (cons num j) #f)))))))))))
    (let ((i0 (skip-ws 0)))
      (if (and (fx< i0 n) (char=? (string-ref s i0) #\{))
        (let lp ((i (skip-ws (fx+ i0 1))))
          (cond
           ((fx>= i n) #f)
           ((char=? (string-ref s i) #\}) ht)
           (else
            (let ((kp (read-str i)))
              (if (not kp)
                #f
                (let ((ic (skip-ws (cdr kp))))
                  (if (and (fx< ic n) (char=? (string-ref s ic) #\:))
                    (let ((vp (read-val (fx+ ic 1))))
                      (if (not vp)
                        #f
                        (begin
                          (hash-put! ht (car kp) (car vp))
                          (let ((inext (skip-ws (cdr vp))))
                            (cond
                             ((and (fx< inext n) (char=? (string-ref s inext) #\,))
                              (lp (skip-ws (fx+ inext 1))))
                             ((and (fx< inext n) (char=? (string-ref s inext) #\}))
                              ht)
                             (else #f))))))
                    #f)))))))
        #f))))

(def (%find-eval-worker-bin)
  (let ((env-path (host-env-get "KONTINUUM_METAL_EVAL_WORKER" #f))
        (default-path (host-build-runtime-subpath "runtime/kontinuum-metal-eval-worker")))
    (cond
      ((and (string? env-path) (host-storage-file-exists? env-path)) env-path)
      ((host-storage-file-exists? default-path) default-path)
      (else #f))))

(def (run-isolated-metal-eval (op : :string) (msl-src : :string) (msl-fn : :string)
                              (dim : :fixnum) (batch : :fixnum) (timeout-s : :fixnum))
  (let ((worker-bin (%find-eval-worker-bin)))
    (if worker-bin
      (with-catch
        (lambda (_e)
          (hash ("status" "subprocess-spawn-fault")
                ("exact_0ulp" #f)
                ("weight_intact" #f)
                ("worker_healthy" #f)
                ("compile_us" 0)
                ("baseline_us" 0)
                ("candidate_us" 0)
                ("isolated_subprocess" #t)))
        (lambda ()
          (let-values (((exit-code out to?)
                        (host-process-run-capture
                          worker-bin
                          (list op msl-fn
                                (number->string dim)
                                (number->string batch)
                                (number->string timeout-s))
                          stdin-str: msl-src
                          stderr-to-stdout?: #f)))
            (let* ((nl (and (string? out) (string-index out #\newline)))
                   (line (cond
                           ((not (string? out)) #f)
                           (nl (substring out 0 nl))
                           ((fx> (string-length out) 0) out)
                           (else #f))))
              (cond
                ((and (not to?) (fx= exit-code 0) (string? line))
                 (let ((parsed (%parse-flat-json-object line)))
                   (if (hash-table? parsed)
                     parsed
                     (hash ("status" "subprocess-parse-fault")
                           ("exact_0ulp" #f)
                           ("weight_intact" #f)
                           ("worker_healthy" #f)
                           ("compile_us" 0)
                           ("baseline_us" 0)
                           ("candidate_us" 0)
                           ("isolated_subprocess" #t)))))
                ((or to? (fx= exit-code 124))
                 (hash ("status" "timeout-fault")
                       ("exact_0ulp" #f)
                       ("weight_intact" #f)
                       ("worker_healthy" #f)
                       ("compile_us" 0)
                       ("baseline_us" 0)
                       ("candidate_us" 0)
                       ("isolated_subprocess" #t)))
                (else
                 (hash ("status" "subprocess-crash-fault")
                       ("exact_0ulp" #f)
                       ("weight_intact" #f)
                       ("worker_healthy" #f)
                       ("compile_us" 0)
                       ("baseline_us" 0)
                       ("candidate_us" 0)
                       ("isolated_subprocess" #t))))))))
      (let* ((rc     (c-kont-metal-eval-candidate-0ulp op msl-src msl-fn dim batch))
             (m-ok?  (fx= (c-kont-metal-eval-is-healthy) 1))
             (m-stat (cond
                       ((fx= rc 1)  "qualified-0ulp")
                       ((fx= rc 0)  "diff-mismatch")
                       ((fx= rc -1) "compile-failed")
                       ((fx= rc -2) "worker-broken")
                       ((fx= rc -3) "weight-mutated-fault")
                       (else        "gpu-fault"))))
        (hash ("status" m-stat)
              ("exact_0ulp" (fx= rc 1))
              ("weight_intact" (not (fx= rc -3)))
              ("worker_healthy" m-ok?)
              ("compile_us" (c-kont-metal-eval-last-compile-us))
              ("baseline_us" (c-kont-metal-eval-last-baseline-us))
              ("candidate_us" (c-kont-metal-eval-last-candidate-us))
              ("isolated_subprocess" #f))))))

(def (make-metal-evolution-hw-actuator)
  (make-evolution-hw-actuator-capability
    'apple-metal-evolution-hw
    (lambda () (fx= (c-kont-metal-available) 1))
    run-isolated-metal-eval
    c-kont-metal-promote-certified-pso
    (lambda ()
      (c-kont-metal-rollback-psos)
      (c-kont-metal-eval-reset-worker))
    c-kont-metal-pso-generation))

;; Dock the live Metal hardware actuator onto wait-free `CapabilityRegistry.`
;; (`'evolution.hw-actuator`) so every actor thread observes it atomically.
(register-evolution-hw-actuator! (make-metal-evolution-hw-actuator))

(def (make-runtime-evolution-engine (total-cells : :fixnum := 16)
                                    (peer-b-reserve : :fixnum := 4))
  => evolution-engine
  (make-live-evolution-engine total-cells peer-b-reserve (make-metal-evolution-hw-actuator)))
