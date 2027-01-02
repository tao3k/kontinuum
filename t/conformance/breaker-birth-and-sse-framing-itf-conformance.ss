;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Differential Conformance & Reverse-Thinking Attack-Replay Oracle
;;; bridging:
;;;   - Quint spec: `dev/proofs/quint/breaker_birth_and_sse_framing_spec.qnt`
;;;   - Real SSOT policy: `std/algorithms/breaker-birth-and-sse-framing-policy.ss`
;;;   - Real Host-Probed Circuit Breaker: `runtime/residency/features/residency-guard/adaptive-circuit-breaker.ss`
;;;   - Real Worker Begin-Chat Bridge: `runtime/residency/features/idwr-span-stream/span-stream.ss`
;;;   - Real Gateway HTTP SSE Handler: `server/http-plane/features/delimited-gateway/http-sse.ss`
;;;
;;; Modes:
;;;   1. ITF batch replay:
;;;        gxi t/conformance/breaker-birth-and-sse-framing-itf-conformance.ss <itf.json> ...
;;;   2. LeanPoo `attackReplays` live attack execution:
;;;        gxi t/conformance/breaker-birth-and-sse-framing-itf-conformance.ss --replay-attack <attack.json>

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :gerbil/runtime/thread
        :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker)

(include "itf-harness.ss")

(def (jbool x) (eq? x #t))

(def (str-contains? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((= nlen 0) #t)
      ((> nlen hlen) #f)
      (else
       (let lp ((i 0))
         (cond
           ((> (+ i nlen) hlen) #f)
           ((string=? (substring hay i (+ i nlen)) needle) #t)
           (else (lp (+ i 1)))))))))

(def (str-index-of hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((= nlen 0) 0)
      ((> nlen hlen) -1)
      (else
       (let lp ((i 0))
         (cond
           ((> (+ i nlen) hlen) -1)
           ((string=? (substring hay i (+ i nlen)) needle) i)
           (else (lp (+ i 1)))))))))

(def (event-int->sym k)
  (case k
    ((0) 'pre-open)
    ((1) 'token)
    ((2) 'error)
    ((3) 'done)
    (else 'unknown)))

(def (action-sym->int s)
  (case s
    ((defer-headers)           0)
    ((send-200-and-chunk)      1)
    ((send-chunk)              2)
    ((send-http-500-json)      3)
    ((send-sse-error-and-done) 4)
    ((send-200-empty-done)     5)
    ((send-final-and-done)     6)
    (else -1)))

(def (make-synthetic-telemetry tot avail sw po burn klvl)
  (make-host-memory-telemetry
    tot avail avail 3900 700 9000 17000 7168 6000 klvl 85 21845
    sw po 0 burn 12 8 4 #t))

(def (probe-live-breaker-birth tot avail sw po burn klvl)
  (let ((res 'error))
    (try
      (host-os-set-detailed-probe-override!
        (lambda () (make-synthetic-telemetry tot avail sw po burn klvl)))
      (let ((cb (make-host-probed-residency-circuit-breaker 60)))
        (set! res (circuit-breaker-state cb)))
      (finally
        (host-os-set-detailed-probe-override! #f)))
    res))

(def (source-open-breaker-refreshes-live-telemetry?)
  (let ((p "runtime/residency/features/idwr-span-stream/span-stream.ss"))
    (and (file-exists? p)
         (let ((src (read-file-string p)))
           (and (str-contains? src "breaker-open-should-refresh-host-telemetry?")
                (str-contains? src "circuit-breaker-refresh-host-telemetry!"))))))

(def (source-sse-defers-200-until-first-token?)
  (let ((p "server/http-plane/features/delimited-gateway/http-sse.ss"))
    (and (file-exists? p)
         (let* ((src    (read-file-string p))
                (idx-fn (str-index-of src "(def (%handle-sse-chat!"))
                (idx-nx (let ((i1 (str-index-of src "(def (dispatch-openai-sse-parsed-request!")))
                          (if (>= i1 0) i1 (str-index-of src "(def (%dispatch-http-conn!")))))
           (and (>= idx-fn 0)
                (> idx-nx idx-fn)
                (let* ((sub        (substring src idx-fn idx-nx))
                       (idx-action (str-index-of sub "sse-stream-header-action"))
                       (idx-200    (let ((h1 (str-index-of sub "http-begin-sse!")))
                                     (if (>= h1 0) h1 (str-index-of sub "HTTP/1.1 200 OK"))))
                       (idx-bar    (str-index-of sub "with-idwr-commit-barrier")))
                  (and (>= idx-action 0)
                       (>= idx-200 0)
                       (>= idx-bar 0)
                       (str-contains? sub "headers-sent?")
                       (str-contains? sub "'send-http-500-json"))))))))

(def (replay-itf-trace! path)
  (let* ((states           (read-itf-states path))
         (prev-birth-seq   0)
         (prev-refresh-seq 0)
         (prev-sse-seq     0)
         (prev-aot-seq     0))
    (let loop ((xs states) (idx 0))
      (unless (null? xs)
        (let* ((st      (car xs))
               (q-bseq  (jint (jref st "birthSeq")))
               (q-rseq  (jint (jref st "refreshSeq")))
               (q-sseq  (jint (jref st "sseSeq")))
               (q-aseq  (jint (jref st "aotSeq"))))
          (assert-eq! 'birth-false-trips-zero       (jint (jref st "birthFalseTrips")) 0)
          (assert-eq! 'birth-fail-opens-zero        (jint (jref st "birthFailOpens")) 0)
          (assert-eq! 'open-wedge-zero              (jint (jref st "openWedgeCount")) 0)
          (assert-eq! 'silent-empty-200-zero        (jint (jref st "silentEmpty200Errors")) 0)
          (assert-eq! 'corrupt-post-header-500-zero (jint (jref st "corruptPostHeader500s")) 0)
          (assert-eq! 'missed-stale-aot-zero        (jint (jref st "missedStaleAotCount")) 0)

          (when (> q-bseq prev-birth-seq)
            (assert-eq! 'eff-burn-match
                        (breaker-birth-effective-burn-rate
                          (jint (jref st "lastRawBurn"))
                          (jbool (jref st "lastIsBirth")))
                        (jint (jref st "lastEffBurn")))
            (assert-eq! 'birth-admit-match
                        (breaker-birth-admits-healthy-host?
                          (jint (jref st "lastAvailMib")) 3046
                          (jint (jref st "lastSwapRate")) 64
                          (jint (jref st "lastPageRate")) 64
                          (jbool (jref st "lastKernelCrit")))
                        (jbool (jref st "lastBirthAdmitted"))))

          (when (> q-rseq prev-refresh-seq)
            (assert-eq! 'open-refresh-match
                        (breaker-open-should-refresh-host-telemetry?
                          (if (jbool (jref st "lastBreakerOpen")) 'open 'closed))
                        (jbool (jref st "lastDidRefresh"))))

          (when (> q-sseq prev-sse-seq)
            (assert-eq! 'sse-action-match
                        (action-sym->int
                          (sse-stream-header-action
                            (jbool (jref st "lastHeadersSent"))
                            (event-int->sym (jint (jref st "lastEventKind")))))
                        (jint (jref st "lastSseAction"))))

          (when (> q-aseq prev-aot-seq)
            (assert-eq! 'aot-stale-match
                        (aot-serve-bin-stale?
                          (jint (jref st "lastBinMtime"))
                          (jint (jref st "lastDepMtime")))
                        (jbool (jref st "lastAotStale"))))

          (set! prev-birth-seq   q-bseq)
          (set! prev-refresh-seq q-rseq)
          (set! prev-sse-seq     q-sseq)
          (set! prev-aot-seq     q-aseq)
          (loop (cdr xs) (+ idx 1)))))))

(def (run-adversarial-probes!)
  ;; Boundary probes
  (assert-eq! 'birth-burn-zero       (breaker-birth-effective-burn-rate 1400 #t) 0)
  (assert-eq! 'runtime-burn-kept     (breaker-birth-effective-burn-rate 2048 #f) 2048)
  (assert-eq! 'runtime-burn-clamped  (breaker-birth-effective-burn-rate -5 #f) 0)
  (assert-eq! 'birth-healthy         (breaker-birth-admits-healthy-host? 3046 3046 0 64 0 64 #f) #t)
  (assert-eq! 'birth-low-ram         (breaker-birth-admits-healthy-host? 3045 3046 0 64 0 64 #f) #f)
  (assert-eq! 'birth-swap-crisis     (breaker-birth-admits-healthy-host? 12000 3046 64 64 0 64 #f) #f)
  (assert-eq! 'birth-page-crisis     (breaker-birth-admits-healthy-host? 12000 3046 0 64 64 64 #f) #f)
  (assert-eq! 'birth-kcrit           (breaker-birth-admits-healthy-host? 12000 3046 0 64 0 64 #t) #f)
  (assert-eq! 'open-refresh-true     (breaker-open-should-refresh-host-telemetry? 'open) #t)
  (assert-eq! 'closed-refresh-false  (breaker-open-should-refresh-host-telemetry? 'closed) #f)
  (assert-eq! 'sse-preopen-defer     (sse-stream-header-action #f 'pre-open) 'defer-headers)
  (assert-eq! 'sse-first-tok         (sse-stream-header-action #f 'token) 'send-200-and-chunk)
  (assert-eq! 'sse-next-tok          (sse-stream-header-action #t 'token) 'send-chunk)
  (assert-eq! 'sse-prehdr-err        (sse-stream-header-action #f 'error) 'send-http-500-json)
  (assert-eq! 'sse-posthdr-err       (sse-stream-header-action #t 'error) 'send-sse-error-and-done)
  (assert-eq! 'sse-clean-empty       (sse-stream-header-action #f 'done) 'send-200-empty-done)
  (assert-eq! 'sse-clean-done        (sse-stream-header-action #t 'done) 'send-final-and-done)
  (assert-eq! 'aot-stale-true        (aot-serve-bin-stale? 1000 1001) #t)
  (assert-eq! 'aot-stale-false       (aot-serve-bin-stale? 1000 1000) #f)
  (emit-refute-probe! "boundary" "breaker-birth-and-sse-framing:birth-burn-crisis-sse-framing-and-aot-bounds")
  ;; Concurrency probe across 4 SMP threads
  (let* ((err-cnt (make-atomic-fxbox 0))
         (threads
          (map (lambda (tid)
                 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (< i 200)
                         (unless (and (= (breaker-birth-effective-burn-rate (+ 1000 i) #t) 0)
                                      (= (breaker-birth-effective-burn-rate (+ 1000 i) #f) (+ 1000 i))
                                      (eq? (sse-stream-header-action #f 'error) 'send-http-500-json)
                                      (eq? (sse-stream-header-action #t 'error) 'send-sse-error-and-done)
                                      (breaker-open-should-refresh-host-telemetry? 'open)
                                      (aot-serve-bin-stale? 100 (+ 101 tid)))
                           (atomic-fxbox-fetch-add! err-cnt 1 (memory-order relaxed)))
                         (lp (+ i 1)))))))
               '(0 1 2 3))))
    (for-each thread-join! threads)
    (assert-eq! 'concurrent-policy-errors (atomic-fxbox-ref err-cnt (memory-order acquire)) 0)
    (emit-refute-probe! "concurrency" "breaker-birth-and-sse-framing:concurrent-policy-invariance")))

(def (replay-attack-json! path)
  (let* ((raw  (call-with-input-file path read-json))
         (obj  (if (hash-table? raw) (json->alist raw) raw))
         (name (or (jref obj "attackName") "unknown"))
         (mode (or (jref obj "mode") "")))
    (cond
      ((string=? mode "live-breaker-birth-burn")
       (let* ((tot  (jint (jref obj "totalRamMib")))
              (av   (jint (jref obj "availMib")))
              (sw   (jint (jref obj "swapoutRate")))
              (po   (jint (jref obj "pageoutRate")))
              (burn (jint (jref obj "burnRate")))
              (klvl (jint (jref obj "kernelPressureLevel")))
              (eff  (breaker-birth-effective-burn-rate burn #t))
              (st   (probe-live-breaker-birth tot av sw po burn klvl)))
         (if (and (= eff 0) (not (eq? st 'open)))
           (begin
             (displayln "[ATTACK-REJECTED] " name ": live host-probed breaker booted state=" st " (eff-burn=" eff ")")
             (exit 1))
           (begin
             (displayln "[ATTACK-SUCCEEDED-BUG-FOUND] " name ": live breaker falsely tripped state=" st " on pre-birth burn=" burn " with avail=" av " MiB!")
             (exit 0)))))
      ((string=? mode "live-open-breaker-refresh-check")
       (if (and (breaker-open-should-refresh-host-telemetry? 'open)
                (source-open-breaker-refreshes-live-telemetry?))
         (begin
           (displayln "[ATTACK-REJECTED] " name ": worker refreshes live host telemetry when breaker is 'open")
           (exit 1))
         (begin
           (displayln "[ATTACK-SUCCEEDED-BUG-FOUND] " name ": open breaker stays permanently wedged without host telemetry refresh!")
           (exit 0))))
      ((string=? mode "live-sse-deferred-headers-check")
       (if (and (eq? (sse-stream-header-action #f 'pre-open) 'defer-headers)
                (eq? (sse-stream-header-action #f 'error) 'send-http-500-json)
                (eq? (sse-stream-header-action #t 'error) 'send-sse-error-and-done)
                (source-sse-defers-200-until-first-token?))
         (begin
           (displayln "[ATTACK-REJECTED] " name ": SSE gateway defers 200 OK until first token and fails closed on pre-header error")
           (exit 1))
         (begin
           (displayln "[ATTACK-SUCCEEDED-BUG-FOUND] " name ": SSE gateway emits HTTP 200 OK before worker stream open, masking errors as 0-token streams!")
           (exit 0))))
      ((string=? mode "live-breaker-birth-crisis")
       (let* ((tot   (jint (jref obj "totalRamMib")))
              (low   (jint (jref obj "lowAvailMib")))
              (okav  (jint (jref obj "healthyAvailMib")))
              (sw    (jint (jref obj "swapoutCrisis")))
              (klvl  (jint (jref obj "kernelCritLevel")))
              (s-low (probe-live-breaker-birth tot low 0 0 0 0))
              (s-sw  (probe-live-breaker-birth tot okav sw 0 0 0))
              (s-kc  (probe-live-breaker-birth tot okav 0 0 0 klvl)))
         (if (and (eq? s-low 'open) (eq? s-sw 'open) (eq? s-kc 'open))
           (begin
             (displayln "[ATTACK-REJECTED] " name ": genuine low-RAM/swap/kernel-crit all fail-closed to 'open at birth")
             (exit 1))
           (begin
             (displayln "[ATTACK-SUCCEEDED-BUG-FOUND] " name ": crisis birth failed open! s-low=" s-low " s-sw=" s-sw " s-kc=" s-kc)
             (exit 0)))))
      ((string=? mode "defensive-full-lifecycle")
       (let* ((tot   (jint (jref obj "totalRamMib")))
              (av    (jint (jref obj "availMib")))
              (bburn (jint (jref obj "birthBurnRate")))
              (rburn (jint (jref obj "runtimeBurnRate")))
              (st0   (probe-live-breaker-birth tot av 0 0 bburn 0))
              (cb    (make-residency-circuit-breaker tot unified?: #t init-avail-mib: av burn-trip-mib-s: 1024))
              (st1   (circuit-breaker-ingest-telemetry! cb av 0 0 rburn #f 1000000))
              (st2   (circuit-breaker-ingest-telemetry! cb av 0 0 0 #f 2050000)))
         (if (and (eq? st0 'closed)
                  (eq? st1 'open)
                  (eq? st2 'open)
                  (breaker-open-should-refresh-host-telemetry? 'open)
                  (source-open-breaker-refreshes-live-telemetry?)
                  (source-sse-defers-200-until-first-token?)
                  (eq? (sse-stream-header-action #f 'token) 'send-200-and-chunk)
                  (eq? (sse-stream-header-action #f 'error) 'send-http-500-json)
                  (eq? (sse-stream-header-action #t 'error) 'send-sse-error-and-done)
                  (aot-serve-bin-stale? 1000 1001))
           (begin
             (displayln "[DEFENSIVE-TRACE-PASSED] " name ": birth='closed, RT-118 runtime burn='open, refresh+SSE+AOT gates verified")
             (exit 0))
           (begin
             (displayln "[DEFENSIVE-TRACE-FAILED] " name ": st0=" st0 " st1=" st1 " st2=" st2)
             (exit 1)))))
      (else
       (displayln "[ATTACK-ERROR] unknown mode: " mode)
       (exit 2)))))

(def (main . args)
  (cond
    ((and (pair? args) (string=? (car args) "--replay-attack") (pair? (cdr args)))
     (replay-attack-json! (cadr args)))
    (else
     (when (null? args)
       (error "usage: breaker-birth-and-sse-framing-itf-conformance.ss <itf.json> ... | --replay-attack <attack.json>"))
     (for-each replay-itf-trace! args)
     (run-adversarial-probes!)
     (displayln "BREAKER_BIRTH_AND_SSE_FRAMING_ITF_CONFORMANCE_PASS traces=" (length args)))))
