;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/microkernel-gateway/incremental-witness.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/incremental-witness)

(include "conformance-funflow-runner.ss")

(def (%ref-for-kind rk)
  (case rk
    ((1) "live")
    ((2) "snapshots/snap-a.json")
    ((3) "snapshots/sub/snap-b.json")
    (else "../etc/passwd")))

(.def (ServerDeltaStrataIncrementalWitnessSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-delta-strata-incremental-witness-safety"
  source-path:          "server/http-plane/features/microkernel-gateway/incremental-witness.ss"
  boundary-probe-id:    "server-delta-strata-incremental-witness-safety:bounds"
  concurrency-probe-id: "server-delta-strata-incremental-witness-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed constants & route matching
    (cf-assert-true!  "route-sealed" (incremental-witness-route-sealed?))
    (cf-assert-eq!    "max-path"     +incremental-witness-max-path-bytes+ 4096)
    (cf-assert-eq!    "max-body"     +incremental-witness-max-body-bytes+ 65536)
    (cf-assert-true!  "match-ok"     (incremental-witness-route-match? "POST" "/v1/timelines/diff-snapshots"))
    (cf-assert-false! "match-get"    (incremental-witness-route-match? "GET" "/v1/timelines/diff-snapshots"))
    (cf-assert-false! "match-other"  (incremental-witness-route-match? "POST" "/v1/other"))
    (cf-assert-false! "match-nonstr" (incremental-witness-route-match? 'POST "/v1/timelines/diff-snapshots"))

    ;; 2. Single-pass snapshot ref validator (live, normal path, traversal, control chars, whitespace, length)
    (cf-assert-true!  "ref-live"     (incremental-witness-snapshot-ref-valid? "live"))
    (cf-assert-true!  "ref-rel"      (incremental-witness-snapshot-ref-valid? "snaps/a.json"))
    (cf-assert-true!  "ref-dots-ok"  (incremental-witness-snapshot-ref-valid? "snaps/v1..v2.json"))
    (cf-assert-false! "ref-empty"    (incremental-witness-snapshot-ref-valid? ""))
    (cf-assert-false! "ref-ws"       (incremental-witness-snapshot-ref-valid? "   "))
    (cf-assert-false! "ref-nonstr"   (incremental-witness-snapshot-ref-valid? 42))
    (cf-assert-false! "ref-dotdot1"  (incremental-witness-snapshot-ref-valid? ".."))
    (cf-assert-false! "ref-dotdot2"  (incremental-witness-snapshot-ref-valid? "../secret"))
    (cf-assert-false! "ref-dotdot3"  (incremental-witness-snapshot-ref-valid? "a/../b"))
    (cf-assert-false! "ref-dotdot4"  (incremental-witness-snapshot-ref-valid? "a/.."))
    (cf-assert-false! "ref-bslash"   (incremental-witness-snapshot-ref-valid? "a\\..\\b"))
    (cf-assert-false! "ref-ctrl-lf"  (incremental-witness-snapshot-ref-valid? "a\nb"))
    (cf-assert-false! "ref-ctrl-del" (incremental-witness-snapshot-ref-valid? (string #\a (integer->char 127))))
    (cf-assert-false! "ref-too-long" (incremental-witness-snapshot-ref-valid? (make-string 4097 #\a)))

    ;; 3. Pure diff request validator (413 oversized, 400 invalid JSON, 400 bad param, 200 valid)
    (let-values (((ok? code _eb _lp _rp _dt)
                  (incremental-witness-validate-diff-request (make-string 65537 #\space))))
      (cf-assert-false! "val-413-ok" ok?)
      (cf-assert-eq!    "val-413-cd" code 413))
    (let-values (((ok? code _eb _lp _rp _dt)
                  (incremental-witness-validate-diff-request "{bad")))
      (cf-assert-false! "val-json-ok" ok?)
      (cf-assert-eq!    "val-json-cd" code 400))
    (let-values (((ok? code _eb _lp _rp _dt)
                  (incremental-witness-validate-diff-request
                    "{\"left_path\":\"../escape\",\"right_path\":\"live\"}")))
      (cf-assert-false! "val-dd-ok" ok?)
      (cf-assert-eq!    "val-dd-cd" code 400))
    (let-values (((ok? code _eb _lp _rp _dt)
                  (incremental-witness-validate-diff-request
                    "{\"left_path\":\"live\",\"right_path\":\"live\",\"domain_tag\":false}")))
      (cf-assert-false! "val-dt-ok" ok?)
      (cf-assert-eq!    "val-dt-cd" code 400))
    (let-values (((ok? code _eb lp rp dt)
                  (incremental-witness-validate-diff-request
                    "{\"left_path\":\"live\",\"right_path\":\"snaps/b.json\",\"domain_tag\":7}")))
      (cf-assert-true! "val-ok"  ok?)
      (cf-assert-eq!   "val-200" code 200)
      (cf-assert-true! "val-lp"  (string=? lp "live"))
      (cf-assert-true! "val-rp"  (string=? rp "snaps/b.json"))
      (cf-assert-eq!   "val-dt"  dt 7))

    ;; 4. Live route dispatch (`POST /v1/timelines/diff-snapshots`) + non-match returns #f
    (let ((tl (make-policy-bound-timeline)))
      (cf-assert-false! "route-miss"
        (dispatch-policy-incremental-proof-route tl "GET" "/v1/timelines/diff-snapshots" ""))
      (let-values (((c200 ct200 b200)
                    (dispatch-policy-incremental-proof-route
                      tl "POST" "/v1/timelines/diff-snapshots"
                      "{\"left_path\":\"live\",\"right_path\":\"live\",\"domain_tag\":1}")))
        (cf-assert-eq!   "disp-200"    c200 200)
        (cf-assert-true! "disp-200-ct" (string=? ct200 "application/json"))
        (cf-assert-true! "disp-200-b"  (fx> (string-length b200) 0)))
      (let-values (((c413 _ct413 _b413)
                    (dispatch-policy-incremental-proof-route
                      tl "POST" "/v1/timelines/diff-snapshots" (make-string 65537 #\a))))
        (cf-assert-eq! "disp-413" c413 413))
      (let-values (((c400 _ct400 _b400)
                    (dispatch-policy-incremental-proof-route
                      tl "POST" "/v1/timelines/diff-snapshots"
                      "{\"left_path\":\"a/../b\",\"right_path\":\"live\"}")))
        (cf-assert-eq! "disp-400" c400 400))))

  state-check!:
  (lambda (st _idx)
    (let* ((rk  (cf-jint (cf-jref st "refKind")))
           (bb  (cf-jint (cf-jref st "bodyBytes")))
           (dt  (cf-jint (cf-jref st "domainTag")))
           (hc  (cf-jint (cf-jref st "httpCode")))
           (rs  (cf-jbool (cf-jref st "routeSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (ref (%ref-for-kind rk)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and rs (incremental-witness-route-sealed?)))
      (cf-assert-true!  "st-ref-ok"    (incremental-witness-snapshot-ref-valid? ref))
      (cf-assert-true!  "st-bb-ok"     (and (fx> bb 0) (fx<= bb +incremental-witness-max-body-bytes+)))
      (let-values (((ok? code _eb _lp _rp parsed-dt)
                    (incremental-witness-validate-diff-request
                      (string-append "{\"left_path\":\"live\",\"right_path\":\"" ref
                                     "\",\"domain_tag\":" (number->string dt) "}"))))
        (cf-assert-true! "st-val-ok" ok?)
        (cf-assert-eq!   "st-hc"     code hc)
        (cf-assert-eq!   "st-dt"     parsed-dt dt))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((rk  (fx+ 1 (fxmodulo (fx+ wid it) 3)))
           (ref (%ref-for-kind rk))
           (body (string-append "{\"left_path\":\"live\",\"right_path\":\"" ref "\",\"domain_tag\":7}")))
      (cf-assert-true! "w-sealed" (incremental-witness-route-sealed?))
      (cf-assert-true! "w-ref"    (incremental-witness-snapshot-ref-valid? ref))
      (let-values (((ok? code _eb _lp _rp dt)
                    (incremental-witness-validate-diff-request body)))
        (cf-assert-true! "w-ok" ok?)
        (cf-assert-eq!   "w-200" code 200)
        (cf-assert-eq!   "w-dt"  dt 7))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((rk  (cf-jint (cf-jref final-st "refKind")))
           (bb  (cf-jint (cf-jref final-st "bodyBytes")))
           (ref (%ref-for-kind rk)))
      (cf-assert-false! "atk-ref-rej" (incremental-witness-snapshot-ref-valid? ref))
      (let-values (((ok1 c1 _eb1 _lp1 _rp1 _dt1)
                    (incremental-witness-validate-diff-request (make-string bb #\a)))
                   ((ok2 c2 _eb2 _lp2 _rp2 _dt2)
                    (incremental-witness-validate-diff-request
                      (string-append "{\"left_path\":\"" ref "\",\"right_path\":\"live\"}"))))
        (cf-assert-false! "atk-413-ok" ok1)
        (cf-assert-eq!    "atk-413-cd" c1 413)
        (cf-assert-false! "atk-400-ok" ok2)
        (cf-assert-eq!    "atk-400-cd" c2 400)))))

(def (main . args)
  (conformance-funflow-main! ServerDeltaStrataIncrementalWitnessSafetySpec. args))
