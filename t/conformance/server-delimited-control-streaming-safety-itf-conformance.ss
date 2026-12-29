;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/delimited-gateway/streaming.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (ServerDelimitedControlStreamingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-delimited-control-streaming-safety"
  source-path:          "server/http-plane/features/delimited-gateway/streaming.ss"
  boundary-probe-id:    "server-delimited-control-streaming-safety:bounds"
  concurrency-probe-id: "server-delimited-control-streaming-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"    (delimited-token-streamer-sealed?))
    (cf-assert-true! "streamer"  (object? DelimitedTokenStreamer.))
    (cf-assert-true! "contract"  (object? DelimitedTokenStreamerContract.))
    (cf-assert-eq!   "zero-gpu"  (.@ DelimitedTokenStreamerContract. zero-coordinator-gpu?) #t)
    (cf-assert-eq!   "zero-cas"  (.@ DelimitedTokenStreamerContract. zero-per-token-cas?) #t)
    (cf-assert-eq!   "max-big"   (.@ DelimitedTokenStreamerContract. max-active-big-cap) 1)

    ;; 2. Pure streaming safety envelope boundaries
    (cf-assert-true!  "env-ok"   (idwr-streaming-envelope-admissible? 32000 12 4 4 3 1 1 0 0))
    (cf-assert-true!  "env-z0"   (idwr-streaming-envelope-admissible? 32000 12 0 0 0 1 0 0 0))
    (cf-assert-false! "env-v0"   (idwr-streaming-envelope-admissible? 0 12 4 4 3 1 1 0 0))
    (cf-assert-false! "env-p0"   (idwr-streaming-envelope-admissible? 32000 0 4 4 3 1 1 0 0))
    (cf-assert-false! "env-negt" (idwr-streaming-envelope-admissible? 32000 12 -1 0 0 1 1 0 0))
    (cf-assert-false! "env-nop"  (idwr-streaming-envelope-admissible? 32000 12 4 0 0 1 1 0 0))
    (cf-assert-false! "env-nehi" (idwr-streaming-envelope-admissible? 32000 12 4 3 4 1 1 0 0))
    (cf-assert-false! "env-stp0" (idwr-streaming-envelope-admissible? 32000 12 4 4 3 0 1 0 0))
    (cf-assert-false! "env-big2" (idwr-streaming-envelope-admissible? 32000 12 4 4 3 1 2 0 0))
    (cf-assert-false! "env-gpu1" (idwr-streaming-envelope-admissible? 32000 12 4 4 3 1 1 1 0))
    (cf-assert-false! "env-nan1" (idwr-streaming-envelope-admissible? 32000 12 4 4 3 1 1 0 1))

    ;; 3. Full delimited token stream without early stop (zero per-token CAS handler)
    (let* ((st (make-delimited-token-streamer))
           (seen '())
           (res (with-token-stream-handler
                  st
                  (lambda (step tid piece) (set! seen (cons (list step tid piece) seen)))
                  (lambda (_step _tid _piece) #f)
                  (lambda ()
                    (idwr-eff-emit-piece! st 0 10 "Hel")
                    (idwr-eff-emit-piece! st 1 11 "")
                    (idwr-eff-emit-piece! st 2 12 "lo")
                    (idwr-eff-emit-piece! st 3 13 "!")
                    'stream-complete))))
      (cf-assert-false! "full-stop"  (cdr (assq 'stopped-early res)))
      (cf-assert-eq!    "full-emit"  (cdr (assq 'pieces-emitted res)) 4)
      (cf-assert-eq!    "full-ne"    (cdr (assq 'nonempty-pieces res)) 3)
      (cf-assert-true!  "full-pcs"   (equal? (cdr (assq 'pieces res)) '("Hel" "" "lo" "!")))
      (cf-assert-eq!    "full-val"   (cdr (assq 'value res)) 'stream-complete)
      (cf-assert-eq!    "full-seen"  (length seen) 4)
      (cf-assert-false! "cb-cleared" (atomic-box-ref (.@ st emit-cb-box))))

    ;; 4. Early-stop abort via genuine `:std/control` `abort-current-continuation`
    (let* ((st (make-delimited-token-streamer))
           (steps-executed 0)
           (res (with-token-stream-handler
                  st
                  (lambda (_step _tid _piece) (void))
                  (lambda (step _tid _piece) (fx= step 2))
                  (lambda ()
                    (let lp ((i 0))
                      (when (fx< i 10)
                        (set! steps-executed (fx+ steps-executed 1))
                        (idwr-eff-emit-piece! st i (fx+ 100 i) "tok")
                        (lp (fx+ i 1))))
                    'unreachable))))
      (cf-assert-true!  "ab-stop"   (cdr (assq 'stopped-early res)))
      (cf-assert-eq!    "ab-emit"   (cdr (assq 'pieces-emitted res)) 3)
      (cf-assert-eq!    "ab-ne"     (cdr (assq 'nonempty-pieces res)) 3)
      (cf-assert-eq!    "ab-steps"  steps-executed 3)
      (cf-assert-false! "ab-cb-clr" (atomic-box-ref (.@ st emit-cb-box))))

    ;; 5. Multi-chunk stream-decode driver (`idwr-eff-stream-decode-with!`) & fail-closed checks
    (let* ((st (make-delimited-token-streamer))
           (reuse-log '())
           (res (with-token-stream-handler
                  st
                  (lambda (_s _t _p) (void))
                  (lambda (_s _t _p) #f)
                  (lambda ()
                    (idwr-eff-stream-decode-with!
                      (lambda (n-now cursor reuse-kv?)
                        (set! reuse-log (cons (list n-now reuse-kv?) reuse-log))
                        `((last-token-id . ,(fx+ cursor n-now))
                          (total-ple-lookups . ,n-now)
                          (total-nan-inf . 0)
                          (end-rss-mb . 512)))
                      (lambda (tid) (string-append "t" (number->string tid)))
                      '(10 20 30) 256 st 6 4 6144)))))
      (cf-assert-false! "drv-stop"   (cdr (assq 'stopped-early res)))
      (cf-assert-eq!    "drv-emit"   (cdr (assq 'pieces-emitted res)) 6)
      (cf-assert-eq!    "drv-ne"     (cdr (assq 'nonempty-pieces res)) 6)
      (cf-assert-true!  "drv-reuse"  (equal? (reverse reuse-log) '((4 #f) (2 #t))))
      (let ((summary (cdr (assq 'value res))))
        (cf-assert-eq! "drv-gen" (cdr (assq 'tokens-generated summary)) 6)
        (cf-assert-eq! "drv-ple" (cdr (assq 'total-ple-lookups summary)) 6)
        (cf-assert-eq! "drv-nan" (cdr (assq 'total-nan-inf summary)) 0))
      (%assert-throws! "bad-steps" (lambda () (idwr-eff-stream-decode! #f st #f "hi" 0 -1 4 6144)))
      (%assert-throws! "bad-chunk" (lambda () (idwr-eff-stream-decode! #f st #f "hi" 0 4 0 6144)))
      (%assert-throws! "bad-hrm"   (lambda () (idwr-eff-stream-decode! #f st #f "hi" 0 4 4 -1)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (delimited-token-streamer-sealed?))
    (let* ((st (make-delimited-token-streamer))
           (res (with-token-stream-handler
                  st
                  (lambda (_s _t _p) (void))
                  (lambda (s _t _p) (fx= s 1))
                  (lambda ()
                    (idwr-eff-emit-piece! st 0 wid "a")
                    (idwr-eff-emit-piece! st 1 (fx+ wid 1) "b")
                    (idwr-eff-emit-piece! st 2 (fx+ wid 2) "c")))))
      (cf-assert-true! "p8-stop" (cdr (assq 'stopped-early res)))
      (cf-assert-eq!   "p8-emit" (cdr (assq 'pieces-emitted res)) 2)
      (cf-assert-true! "p8-env"  (idwr-streaming-envelope-admissible? 32000 8 2 2 2 1 1 0 0))))

  check-state!:
  (lambda (st tag)
    (let ((pe     (cf-st-get st "piecesEmitted" -1))
          (ne     (cf-st-get st "nonemptyPieces" -1))
          (stp    (cf-st-get st "stopHonored" 0))
          (gpu    (cf-st-get st "coordGpuMb" 1))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true! (string-append tag ":pe")     (and (fx>= pe 0) (fx<= pe 5)))
      (cf-assert-true! (string-append tag ":sealed") (and sealed (delimited-token-streamer-sealed?)))
      (cf-assert-true! (string-append tag ":env")
        (idwr-streaming-envelope-admissible? 32000 8 pe pe ne stp 1 gpu 0))
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! ServerDelimitedControlStreamingSafetySpec. args))
