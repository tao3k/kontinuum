;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance & Declarative Attack Replay Oracle for
;;; `entropy-feedback-telemetry`.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy)

(include "itf-harness.ss")

(def (jbool x) (eq? x #t))

(def (%read-json-file path)
  (call-with-input-file path read-json))

(def (%assert-eq! ctx got want)
  (unless (equal? got want)
    (error (string-append "CONFORMANCE-MISMATCH: " ctx) got want)))

(def (%verify-ssot-edge-laws!)
  ;; 1. Monotonic GPU wave-nonce freshness
  (%assert-eq! "fresh-1-0" (silicon-entropy-sample-fresh? 1 0) #t)
  (%assert-eq! "stale-0-0" (silicon-entropy-sample-fresh? 0 0) #f)
  (%assert-eq! "stale-5-5" (silicon-entropy-sample-fresh? 5 5) #f)
  (%assert-eq! "stale-4-5" (silicon-entropy-sample-fresh? 4 5) #f)
  (%assert-eq! "neg-last-seen" (silicon-entropy-sample-fresh? 3 -1) #f)

  ;; 2. Fail-closed entropy sanitizer
  (%assert-eq! "san-0" (silicon-entropy-sanitize-mbits #t 0) 0)
  (%assert-eq! "san-16000" (silicon-entropy-sanitize-mbits #t 16000) 16000)
  (%assert-eq! "san-16001" (silicon-entropy-sanitize-mbits #t 16001) 16000)
  (%assert-eq! "san-neg" (silicon-entropy-sanitize-mbits #t -1) 16000)
  (%assert-eq! "san-nan" (silicon-entropy-sanitize-mbits #f 200) 16000)

  ;; 3. Asymmetric integer EWMA
  (%assert-eq! "ewma-init" (silicon-entropy-ewma-step #f 4000 500) 500)
  (%assert-eq! "ewma-snap-up" (silicon-entropy-ewma-step #t 400 4200) 4200)
  (%assert-eq! "ewma-snap-max" (silicon-entropy-ewma-step #t 6000 4200) 6000)
  (%assert-eq! "ewma-decay" (silicon-entropy-ewma-step #t 1000 200) 800)
  (%assert-eq! "ewma-boundary-3500" (silicon-entropy-ewma-step #t 1000 3500) 1625)
  (%assert-eq! "ewma-boundary-3501" (silicon-entropy-ewma-step #t 1000 3501) 3501)
  (%assert-eq! "ewma-neg-prev" (silicon-entropy-ewma-step #t -100 400) 100)

  ;; 4. Closed-loop horizon governance
  (%assert-eq! "gov-zero-max" (entropy-feedback-govern-gamma 4 4 4 0 #t 400 3000) 0)
  (%assert-eq! "gov-stale-full" (entropy-feedback-govern-gamma 4 4 4 15 #f 400 3000) 8)
  (%assert-eq! "gov-stale-half" (entropy-feedback-govern-gamma 4 3 5 15 #f 400 3000) 5)
  (%assert-eq! "gov-stale-one" (entropy-feedback-govern-gamma 4 1 5 15 #f 400 3000) 1)
  (%assert-eq! "gov-stale-mid" (entropy-feedback-govern-gamma 6 2 8 15 #f 400 3000) 2)
  (%assert-eq! "gov-surprisal-contract" (entropy-feedback-govern-gamma 8 4 8 15 #t 3501 1000) 4)
  (%assert-eq! "gov-low-margin-contract" (entropy-feedback-govern-gamma 8 4 8 15 #t 1500 249) 4)
  (%assert-eq! "gov-margin-250-no-contract" (entropy-feedback-govern-gamma 8 4 8 15 #t 1500 250) 9)
  (%assert-eq! "gov-h-3500-no-contract" (entropy-feedback-govern-gamma 8 4 8 15 #t 3500 500) 9)
  (%assert-eq! "gov-full-accept-preserved" (entropy-feedback-govern-gamma 4 4 4 15 #t 4500 100) 8)
  (%assert-eq! "gov-calm-boost-boundary" (entropy-feedback-govern-gamma 4 3 5 15 #t 1000 2000) 6)
  (%assert-eq! "gov-h-1001-no-boost" (entropy-feedback-govern-gamma 4 3 5 15 #t 1001 2000) 5)
  (%assert-eq! "gov-m-1999-no-boost" (entropy-feedback-govern-gamma 4 3 5 15 #t 1000 1999) 5)
  (%assert-eq! "gov-nacc-1-no-boost" (entropy-feedback-govern-gamma 4 1 2 15 #t 400 3000) 5)
  (%assert-eq! "gov-clamp-max" (entropy-feedback-govern-gamma 14 14 14 15 #t 400 3000) 15)
  (%assert-eq! "gov-cur-0-floor" (entropy-feedback-govern-gamma 0 1 4 15 #t 4500 100) 1)

  ;; 5. Monotonic bounded wiring progress
  (%assert-eq! "wire-step" (wiring-progress-clamp-advised 0 256 1024) 256)
  (%assert-eq! "wire-cap" (wiring-progress-clamp-advised 900 256 1024) 1024)
  (%assert-eq! "wire-neg" (wiring-progress-clamp-advised -5 -10 1024) 0)
  (%assert-eq! "wire-neg-tot" (wiring-progress-clamp-advised 100 50 -10) 0)

  ;; 6. Telemetry snapshot admissibility
  (%assert-eq! "telem-zero" (telemetry-snapshot-admissible? 0 0 0 0 0 0) #t)
  (%assert-eq! "telem-max" (telemetry-snapshot-admissible? 4096 1024 1024 10 20 2) #t)
  (%assert-eq! "telem-oversize" (telemetry-snapshot-admissible? 4097 0 1024 0 0 0) #f)
  (%assert-eq! "telem-neg-pay" (telemetry-snapshot-admissible? -1 0 1024 0 0 0) #f)
  (%assert-eq! "telem-adv-gt-tot" (telemetry-snapshot-admissible? 128 1025 1024 0 0 0) #f)
  (%assert-eq! "telem-neg-adv" (telemetry-snapshot-admissible? 128 -1 1024 0 0 0) #f)
  (%assert-eq! "telem-neg-tot" (telemetry-snapshot-admissible? 128 0 -1 0 0 0) #f)
  (%assert-eq! "telem-neg-skip" (telemetry-snapshot-admissible? 128 0 1024 -1 0 0) #f)
  (%assert-eq! "telem-neg-eval" (telemetry-snapshot-admissible? 128 0 1024 0 -1 0) #f)
  (%assert-eq! "telem-neg-anch" (telemetry-snapshot-admissible? 128 0 1024 0 0 -1) #f))

(def (%verify-step! step-idx st)
  (let* ((gw  (jint (jref st "gpuWaves")))
         (ls  (jint (jref st "lastSeenWaves")))
         (ew  (jint (jref st "ewmaMbits")))
         (gm  (jint (jref st "gamma")))
         (adv (jint (jref st "advisedWiringMb")))
         (tot (jint (jref st "totalWiringMb")))
         (sk  (jint (jref st "skippedBlocks")))
         (ev  (jint (jref st "evalBlocks")))
         (an  (jint (jref st "anchorBlocks")))
         (pb  (jint (jref st "lastPayloadBytes")))
         (sc  (jint (jref st "staleCorruptionCount")))
         (bv  (jint (jref st "boundViolationCount"))))
    (%assert-eq! (string-append "step-" (number->string step-idx) "-nonce")
                 (and (>= ls 0) (<= ls gw)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-ewma")
                 (and (>= ew 0) (<= ew +entropy-fail-closed-mbits+)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-gamma")
                 (and (>= gm 1) (<= gm 15)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-telem")
                 (telemetry-snapshot-admissible? pb adv tot sk ev an) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-stale") sc 0)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-bound") bv 0)))

(def (%verify-itf-file! path)
  (%verify-ssot-edge-laws!)
  (let* ((doc (json->alist (%read-json-file path)))
         (states (jref doc "states")))
    (unless (and (list? states) (pair? states))
      (error "ITF trace missing states" path))
    (let lp ((xs states) (idx 0))
      (when (pair? xs)
        (%verify-step! idx (car xs))
        (lp (cdr xs) (+ idx 1))))))

(def (%replay-attack! trace-path)
  (%verify-ssot-edge-laws!)
  (let* ((doc (json->alist (%read-json-file trace-path)))
         (expect-rej (jbool (jref doc "expectRejected")))
         (states (jref doc "states"))
         (rejected? #f))
    (for-each
      (lambda (s)
        (let ((act (jref s "action")))
          (cond
            ((equal? act "staleNonceReplay")
             (unless (silicon-entropy-sample-fresh?
                       (jint (jref s "gpuWaves"))
                       (jint (jref s "lastSeenWaves")))
               (set! rejected? #t)))
            ((equal? act "sanitizeEntropy")
             (when (= (silicon-entropy-sanitize-mbits
                        (jbool (jref s "finite"))
                        (jint (jref s "rawMbits")))
                      +entropy-fail-closed-mbits+)
               (set! rejected? #t)))
            ((equal? act "governGamma")
             (let ((g (entropy-feedback-govern-gamma
                        (jint (jref s "curGamma"))
                        (jint (jref s "nAcc"))
                        (jint (jref s "batchB"))
                        (jint (jref s "maxGamma"))
                        (jbool (jref s "fresh"))
                        (jint (jref s "hEwmaMbits"))
                        (jint (jref s "marginMilli"))))
                   (forbid-gt (jint (jref s "forbidGammaGt"))))
               (when (<= g forbid-gt) (set! rejected? #t))))
            ((equal? act "telemetryCheck")
             (unless (telemetry-snapshot-admissible?
                       (jint (jref s "payloadBytes"))
                       (jint (jref s "advisedMb"))
                       (jint (jref s "totalMb"))
                       (jint (jref s "skippedBlocks"))
                       (jint (jref s "evalBlocks"))
                       (jint (jref s "anchorBlocks")))
               (set! rejected? #t)))
            ((equal? act "freshCalmBoost")
             (let* ((fr (silicon-entropy-sample-fresh?
                          (jint (jref s "gpuWaves"))
                          (jint (jref s "lastSeenWaves"))))
                    (g  (entropy-feedback-govern-gamma
                          (jint (jref s "curGamma"))
                          (jint (jref s "nAcc"))
                          (jint (jref s "batchB"))
                          (jint (jref s "maxGamma"))
                          fr
                          (jint (jref s "hEwmaMbits"))
                          (jint (jref s "marginMilli")))))
               (unless (and fr (= g (jint (jref s "expectGamma"))))
                 (set! rejected? #t))))
            (else (error "ATTACK-REPLAY: unknown action" act)))))
      states)
    (if expect-rej
      (if rejected?
        (error "ATTACK-REJECTED: policy blocked adversarial trace" trace-path)
        (displayln "ATTACK-UNDETECTED: " trace-path))
      (if rejected?
        (error "DEFENSIVE-TRACE-REJECTED: valid trace blocked" trace-path)
        (displayln "ATTACK-REPLAY-ADMITTED: " trace-path)))))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--replay-attack") (pair? (cdr args)))
     (%replay-attack! (cadr args)))
    ((pair? args)
     (for-each %verify-itf-file! args)
     (displayln "ITF-CONFORMANCE-OK files=" (length args)))
    (else
     (%verify-ssot-edge-laws!)
     (displayln "SSOT-SELF-CHECK-OK"))))
