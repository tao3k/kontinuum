;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance & Declarative Attack Replay Oracle for
;;; `resumable-wiring-and-holographic-moe`.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy)

(include "itf-harness.ss")

(def (jbool x) (eq? x #t))

(def (%read-json-file path)
  (call-with-input-file path read-json))

(def (%assert-eq! ctx got want)
  (unless (equal? got want)
    (error (string-append "CONFORMANCE-MISMATCH: " ctx) got want)))

(def (%verify-ssot-edge-laws!)
  ;; 1. Idempotent single-shot turn release
  (let-values (((r1 t1) (turn-release-once-next #f 1)))
    (%assert-eq! "rel-first-flag" r1 #t)
    (%assert-eq! "rel-first-turns" t1 0))
  (let-values (((r2 t2) (turn-release-once-next #t 0)))
    (%assert-eq! "rel-second-flag" r2 #t)
    (%assert-eq! "rel-second-turns" t2 0))
  (let-values (((r3 t3) (turn-release-once-next #t 2)))
    (%assert-eq! "rel-idemp-flag" r3 #t)
    (%assert-eq! "rel-idemp-turns" t3 2))
  (let-values (((r4 t4) (turn-release-once-next #f 3)))
    (%assert-eq! "rel-dec-flag" r4 #t)
    (%assert-eq! "rel-dec-turns" t4 2))
  (let-values (((r5 t5) (turn-release-once-next #f 0)))
    (%assert-eq! "rel-zero-clamp" t5 0))
  (let-values (((r6 t6) (turn-release-once-next #f -5)))
    (%assert-eq! "rel-neg-clamp" t6 0))

  ;; 2. Resumable quiescent PTE wiring admission
  (%assert-eq! "wire-ok" (wiring-resume-admissible? #t 0 0 8704 8192 32 1465) #t)
  (%assert-eq! "wire-ok-zero-cur" (wiring-resume-admissible? #t 0 0 8704 8192 0 32) #t)
  (%assert-eq! "wire-no-gguf" (wiring-resume-admissible? #f 0 0 12288 8192 32 1465) #f)
  (%assert-eq! "wire-active-thread" (wiring-resume-admissible? #t 1 0 12288 8192 32 1465) #f)
  (%assert-eq! "wire-active-turn" (wiring-resume-admissible? #t 0 1 12288 8192 32 1465) #f)
  (%assert-eq! "wire-low-ram" (wiring-resume-admissible? #t 0 0 8703 8192 32 1465) #f)
  (%assert-eq! "wire-neg-floor" (wiring-resume-admissible? #t 0 0 12288 -1 32 1465) #f)
  (%assert-eq! "wire-done" (wiring-resume-admissible? #t 0 0 12288 8192 1465 1465) #f)
  (%assert-eq! "wire-zero-tot" (wiring-resume-admissible? #t 0 0 12288 8192 0 0) #f)
  (%assert-eq! "wire-neg-cur" (wiring-resume-admissible? #t 0 0 12288 8192 -1 1465) #f)

  ;; 3. Monotonic bounded cursor advance
  (%assert-eq! "cur-step" (wiring-cursor-advance 32 32 1465) 64)
  (%assert-eq! "cur-cap" (wiring-cursor-advance 1450 32 1465) 1465)
  (%assert-eq! "cur-neg" (wiring-cursor-advance -5 -10 100) 0)
  (%assert-eq! "cur-neg-tot" (wiring-cursor-advance 10 32 -1) 0)

  ;; 4. Quiescent MoE holographic attach admission
  (%assert-eq! "holo-ok" (holographic-moe-attach-admissible? #t #f 0 8704 8192 6872) #t)
  (%assert-eq! "holo-ok-max" (holographic-moe-attach-admissible? #t #f 0 8704 8192 65536) #t)
  (%assert-eq! "holo-dense" (holographic-moe-attach-admissible? #f #f 0 12288 8192 6872) #f)
  (%assert-eq! "holo-dup" (holographic-moe-attach-admissible? #t #t 0 12288 8192 6872) #f)
  (%assert-eq! "holo-inflight" (holographic-moe-attach-admissible? #t #f 1 12288 8192 6872) #f)
  (%assert-eq! "holo-low-ram" (holographic-moe-attach-admissible? #t #f 0 8703 8192 6872) #f)
  (%assert-eq! "holo-neg-floor" (holographic-moe-attach-admissible? #t #f 0 12288 -1 6872) #f)
  (%assert-eq! "holo-zero-buf" (holographic-moe-attach-admissible? #t #f 0 12288 8192 0) #f)
  (%assert-eq! "holo-over-buf" (holographic-moe-attach-admissible? #t #f 0 12288 8192 65537) #f)

  ;; 5. Teardown completeness & zero-bleed turn isolation
  (%assert-eq! "td-open-live" (holographic-teardown-complete? #t #t #t) #t)
  (%assert-eq! "td-closed-clean" (holographic-teardown-complete? #f #f #f) #t)
  (%assert-eq! "td-closed-tap-leak" (holographic-teardown-complete? #t #f #f) #f)
  (%assert-eq! "td-closed-cr-leak" (holographic-teardown-complete? #f #t #f) #f)
  (%assert-eq! "iso-no-cr" (holographic-turn-isolation-valid? #f #t #f) #t)
  (%assert-eq! "iso-idle" (holographic-turn-isolation-valid? #t #f #f) #t)
  (%assert-eq! "iso-cleared" (holographic-turn-isolation-valid? #t #t #t) #t)
  (%assert-eq! "iso-bleed" (holographic-turn-isolation-valid? #t #t #f) #f))

(def (%verify-step! step-idx st)
  (let* ((open? (jbool (jref st "sessionOpen")))
         (moe?  (jbool (jref st "isMoeModel")))
         (turns (jint (jref st "activeTurns")))
         (wth   (jint (jref st "wiringActiveThreads")))
         (cur   (jint (jref st "wiringCursorMb")))
         (tot   (jint (jref st "wiringTotalMb")))
         (tap?  (jbool (jref st "tapLive")))
         (cr?   (jbool (jref st "corouterLive")))
         (slc?  (jbool (jref st "slcClearedForTurn")))
         (uf    (jint (jref st "underflowCount")))
         (lk    (jint (jref st "uafLeakCount"))))
    (%assert-eq! (string-append "step-" (number->string step-idx) "-turns")
                 (and (>= turns 0) (= uf 0)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-wire")
                 (and (>= cur 0) (<= cur tot) (>= wth 0) (<= wth 1)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-dense")
                 (or moe? (and (not tap?) (not cr?))) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-teardown")
                 (and (holographic-teardown-complete? tap? cr? open?) (= lk 0)) #t)
    (%assert-eq! (string-append "step-" (number->string step-idx) "-isolation")
                 (holographic-turn-isolation-valid? cr? (> turns 0) slc?) #t)))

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
            ((equal? act "turnReleaseOnce")
             (let-values (((_rel nxt) (turn-release-once-next
                                        (jbool (jref s "alreadyReleased"))
                                        (jint (jref s "activeTurns")))))
               (when (>= nxt 0) (set! rejected? #t))))
            ((equal? act "wiringResume")
             (unless (wiring-resume-admissible?
                       (jbool (jref s "hasGguf"))
                       (jint (jref s "activeThreads"))
                       (jint (jref s "activeTurns"))
                       (jint (jref s "availRamMb"))
                       (jint (jref s "floorRamMb"))
                       (jint (jref s "cursorMb"))
                       (jint (jref s "totalMb")))
               (set! rejected? #t)))
            ((equal? act "holographicAttach")
             (unless (holographic-moe-attach-admissible?
                       (jbool (jref s "hasMoe"))
                       (jbool (jref s "alreadyAttached"))
                       (jint (jref s "activeTurns"))
                       (jint (jref s "availRamMb"))
                       (jint (jref s "floorRamMb"))
                       (jint (jref s "totalBufBytes")))
               (set! rejected? #t)))
            ((equal? act "teardownCheck")
             (unless (holographic-teardown-complete?
                       (jbool (jref s "tapLive"))
                       (jbool (jref s "corouterLive"))
                       (jbool (jref s "sessionOpen")))
               (set! rejected? #t)))
            ((equal? act "turnIsolation")
             (unless (holographic-turn-isolation-valid?
                       (jbool (jref s "corouterAttached"))
                       (jbool (jref s "turnActive"))
                       (jbool (jref s "slcCleared")))
               (set! rejected? #t)))
            ((equal? act "safeTurnRelease")
             (let-values (((rel nxt) (turn-release-once-next
                                       (jbool (jref s "alreadyReleased"))
                                       (jint (jref s "activeTurns")))))
               (unless (and rel (= nxt (jint (jref s "expectTurns"))))
                 (set! rejected? #t))))
            ((equal? act "safeWiringResumeAndAdvance")
             (let* ((ok? (wiring-resume-admissible?
                           (jbool (jref s "hasGguf"))
                           (jint (jref s "activeThreads"))
                           (jint (jref s "activeTurns"))
                           (jint (jref s "availRamMb"))
                           (jint (jref s "floorRamMb"))
                           (jint (jref s "cursorMb"))
                           (jint (jref s "totalMb"))))
                    (nxt (wiring-cursor-advance
                           (jint (jref s "cursorMb"))
                           (jint (jref s "sliceMb"))
                           (jint (jref s "totalMb")))))
               (unless (and ok? (= nxt (jint (jref s "expectCursor"))))
                 (set! rejected? #t))))
            ((equal? act "safeHolographicAttach")
             (unless (holographic-moe-attach-admissible?
                       (jbool (jref s "hasMoe"))
                       (jbool (jref s "alreadyAttached"))
                       (jint (jref s "activeTurns"))
                       (jint (jref s "availRamMb"))
                       (jint (jref s "floorRamMb"))
                       (jint (jref s "totalBufBytes")))
               (set! rejected? #t)))
            ((equal? act "safeTurnIsolation")
             (unless (holographic-turn-isolation-valid?
                       (jbool (jref s "corouterAttached"))
                       (jbool (jref s "turnActive"))
                       (jbool (jref s "slcCleared")))
               (set! rejected? #t)))
            ((equal? act "safeTeardown")
             (unless (holographic-teardown-complete?
                       (jbool (jref s "tapLive"))
                       (jbool (jref s "corouterLive"))
                       (jbool (jref s "sessionOpen")))
               (set! rejected? #t)))
            (else (error "unknown replay action" act)))))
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
