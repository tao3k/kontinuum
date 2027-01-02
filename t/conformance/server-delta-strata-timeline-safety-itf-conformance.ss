;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/microkernel-gateway/timeline-binding.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/timeline-binding)

(include "conformance-funflow-runner.ss")

(def (%make-mock-timeline)
  (.o
    .summary:
    (lambda ()
      (let ((h (make-hash-table)))
        (hash-put! h "sessions" 1)
        h))
    .record-turn!:
    (lambda (sid ctok mdl dtag _cp kv-tier: (kvt "fp32") idwr-cut-seal: (cut 0))
      (let ((h (make-hash-table)))
        (hash-put! h "session_id" sid)
        (hash-put! h "cursor_tok" ctok)
        (hash-put! h "model" mdl)
        (hash-put! h "domain_tag" dtag)
        (hash-put! h "kv_tier" kvt)
        (hash-put! h "idwr_cut_seal" cut)
        (values #t 200 h)))
    .rewind!:
    (lambda (sid tturn dtag _cp target-model-spec: (tmdl #f) target-kv-tier: (tkvt #f) allow-cross-policy?: (xpol? #f))
      (let ((h (make-hash-table)))
        (hash-put! h "session_id" sid)
        (hash-put! h "target_turn" tturn)
        (hash-put! h "domain_tag" dtag)
        (hash-put! h "cross_policy" xpol?)
        (values #t 200 h)))
    .fork-branch!:
    (lambda (ss at ds dtag)
      (let ((h (make-hash-table)))
        (hash-put! h "src_session" ss)
        (hash-put! h "at_turn" at)
        (hash-put! h "dst_session" ds)
        (hash-put! h "domain_tag" dtag)
        (values #t 200 h)))
    .merge-branches!:
    (lambda (ts ls rs dtag _cp winner-cursor: (wcur #f) target-kv-tier: (tkvt #f) allow-cross-policy?: (xpol? #f) materialize?: (mat? #f))
      (let ((h (make-hash-table)))
        (hash-put! h "target_session" ts)
        (hash-put! h "left_session" ls)
        (hash-put! h "right_session" rs)
        (hash-put! h "domain_tag" dtag)
        (hash-put! h "materialize" mat?)
        (values #t 200 h)))
    .save-disk!:
    (lambda (dir)
      (values #t 200 dir))
    .load-disk!:
    (lambda (dir)
      (values #t 200 dir))))

(def (%dispatch-code tl method path body)
  (let ((res (call-with-values
               (lambda () (dispatch-policy-timeline-route tl #f method path body))
               list)))
    (if (and (pair? res) (fixnum? (car res)))
      (car res)
      #f)))

(.def (ServerDeltaStrataTimelineSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-delta-strata-timeline-safety"
  source-path:          "server/http-plane/features/microkernel-gateway/timeline-binding.ss"
  boundary-probe-id:    "server-delta-strata-timeline-safety:bounds"
  concurrency-probe-id: "server-delta-strata-timeline-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) route admission table
    (cf-assert-true!  "rt-get-tl"     (timeline-route-admitted? "GET"  "/v1/timelines"))
    (cf-assert-true!  "rt-post-rec"   (timeline-route-admitted? "POST" "/v1/timelines/record"))
    (cf-assert-true!  "rt-post-rew"   (timeline-route-admitted? "POST" "/v1/timelines/rewind"))
    (cf-assert-true!  "rt-post-fork"  (timeline-route-admitted? "POST" "/v1/timelines/fork"))
    (cf-assert-true!  "rt-post-merge" (timeline-route-admitted? "POST" "/v1/timelines/merge"))
    (cf-assert-true!  "rt-post-save"  (timeline-route-admitted? "POST" "/v1/timelines/save"))
    (cf-assert-true!  "rt-post-load"  (timeline-route-admitted? "POST" "/v1/timelines/load"))
    (cf-assert-false! "rt-del-rej"    (timeline-route-admitted? "DELETE" "/v1/timelines"))
    (cf-assert-false! "rt-get-rec"    (timeline-route-admitted? "GET"  "/v1/timelines/record"))
    (cf-assert-false! "rt-post-unk"   (timeline-route-admitted? "POST" "/v1/timelines/unknown"))

    ;; 2. Zero-alloc single-pass path traversal validator
    (cf-assert-true!  "path-ok-1"     (timeline-safe-disk-path? "/var/lib/kontinuum/tl"))
    (cf-assert-true!  "path-ok-2"     (timeline-safe-disk-path? "snapshots/run-1.bin"))
    (cf-assert-true!  "path-ok-dot1"  (timeline-safe-disk-path? "./local/a..b/file"))
    (cf-assert-false! "path-non-str"  (timeline-safe-disk-path? #f))
    (cf-assert-false! "path-empty"    (timeline-safe-disk-path? ""))
    (cf-assert-false! "path-dotdot"   (timeline-safe-disk-path? ".."))
    (cf-assert-false! "path-mid-dd"   (timeline-safe-disk-path? "/tmp/../etc/passwd"))
    (cf-assert-false! "path-tail-dd"  (timeline-safe-disk-path? "/tmp/sub/.."))
    (cf-assert-false! "path-bs-dd"    (timeline-safe-disk-path? "a\\..\\b"))
    (cf-assert-false! "path-nul"      (timeline-safe-disk-path? (string #\a #\nul #\b)))

    ;; 3. Fail-closed 503 when timeline object is missing/invalid; #f for unknown routes
    (cf-assert-eq!    "no-tl-get"     (%dispatch-code #f "GET"  "/v1/timelines" "") 503)
    (cf-assert-eq!    "no-tl-post"    (%dispatch-code #f "POST" "/v1/timelines/record" "{}") 503)
    (cf-assert-false! "unk-route-get" (dispatch-policy-timeline-route #f #f "GET" "/v1/other" ""))
    (cf-assert-false! "unk-route-pst" (dispatch-policy-timeline-route #f #f "POST" "/v1/other" "{}"))
    (cf-assert-false! "unk-method"    (dispatch-policy-timeline-route #f #f "PUT" "/v1/timelines" ""))

    ;; 4. Live dispatch across all 7 routes + fail-closed 400 checks
    (let ((tl (%make-mock-timeline)))
      (let-values (((code ct body) (dispatch-policy-timeline-route tl #f "GET" "/v1/timelines" "")))
        (cf-assert-eq! "get-200" code 200)
        (cf-assert-true! "get-ct" (string=? ct "application/json"))
        (cf-assert-true! "get-ok" (string? body)))
      (cf-assert-eq! "rec-200"
        (%dispatch-code tl "POST" "/v1/timelines/record"
          "{\"session_id\":\"s1\",\"cursor_tok\":7,\"model\":\"llama4\",\"domain_tag\":11}")
        200)
      (cf-assert-eq! "rec-empty-sid-400"
        (%dispatch-code tl "POST" "/v1/timelines/record"
          "{\"session_id\":\"\",\"cursor_tok\":7,\"model\":\"llama4\",\"domain_tag\":11}")
        400)
      (cf-assert-eq! "rec-empty-mdl-400"
        (%dispatch-code tl "POST" "/v1/timelines/record"
          "{\"session_id\":\"s1\",\"cursor_tok\":7,\"model\":\"\",\"domain_tag\":11}")
        400)
      (cf-assert-eq! "rec-bad-cut-400"
        (%dispatch-code tl "POST" "/v1/timelines/record"
          "{\"session_id\":\"s1\",\"cursor_tok\":7,\"model\":\"m\",\"domain_tag\":11,\"idwr_cut_seal\":false}")
        400)
      (cf-assert-eq! "rew-200"
        (%dispatch-code tl "POST" "/v1/timelines/rewind"
          "{\"session_id\":\"s1\",\"target_turn\":0,\"domain_tag\":11,\"allow_cross_policy\":false}")
        200)
      (cf-assert-eq! "rew-bad-bool-400"
        (%dispatch-code tl "POST" "/v1/timelines/rewind"
          "{\"session_id\":\"s1\",\"target_turn\":0,\"domain_tag\":11,\"allow_cross_policy\":\"false\"}")
        400)
      (cf-assert-eq! "fork-200"
        (%dispatch-code tl "POST" "/v1/timelines/fork"
          "{\"src_session\":\"s1\",\"at_turn\":1,\"dst_session\":\"s2\",\"domain_tag\":11}")
        200)
      (cf-assert-eq! "fork-empty-dst-400"
        (%dispatch-code tl "POST" "/v1/timelines/fork"
          "{\"src_session\":\"s1\",\"at_turn\":1,\"dst_session\":\"\",\"domain_tag\":11}")
        400)
      (cf-assert-eq! "merge-200"
        (%dispatch-code tl "POST" "/v1/timelines/merge"
          "{\"target_session\":\"t\",\"left_session\":\"l\",\"right_session\":\"r\",\"domain_tag\":11,\"materialize\":true}")
        200)
      (cf-assert-eq! "merge-bad-mat-400"
        (%dispatch-code tl "POST" "/v1/timelines/merge"
          "{\"target_session\":\"t\",\"left_session\":\"l\",\"right_session\":\"r\",\"domain_tag\":11,\"materialize\":\"no\"}")
        400)
      (cf-assert-eq! "save-200"
        (%dispatch-code tl "POST" "/v1/timelines/save" "{\"path\":\"/tmp/tl-snap\"}")
        200)
      (cf-assert-eq! "save-dd-400"
        (%dispatch-code tl "POST" "/v1/timelines/save" "{\"path\":\"/tmp/../etc\"}")
        400)
      (cf-assert-eq! "load-200"
        (%dispatch-code tl "POST" "/v1/timelines/load" "{\"path\":\"/tmp/tl-snap\"}")
        200)
      (cf-assert-eq! "load-empty-400"
        (%dispatch-code tl "POST" "/v1/timelines/load" "{\"path\":\"\"}")
        400)))

  state-check!:
  (lambda (st _idx)
    (let* ((adm  (cf-jbool (cf-jref st "routeAdmitted")))
           (rdy  (cf-jbool (cf-jref st "timelineReady")))
           (fok  (cf-jbool (cf-jref st "fieldsValid")))
           (psaf (cf-jbool (cf-jref st "pathSafe")))
           (code (cf-jint  (cf-jref st "statusCode")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (tl   (%make-mock-timeline)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-adm"       adm)
      (cf-assert-true!  "st-rdy"       rdy)
      (cf-assert-true!  "st-fok"       fok)
      (cf-assert-true!  "st-psaf"      psaf)
      (cf-assert-eq!    "st-code"
        (%dispatch-code tl "POST" "/v1/timelines/save" "{\"path\":\"/var/tl/ok\"}")
        code)))

  concurrency-step!:
  (lambda (wid it)
    (let ((tl (%make-mock-timeline)))
      (cf-assert-true!  "w-admitted" (timeline-route-admitted? "POST" "/v1/timelines/record"))
      (cf-assert-false! "w-dd-rej"   (timeline-safe-disk-path? "/a/../b"))
      (cf-assert-eq!    "w-rec-200"
        (%dispatch-code tl "POST" "/v1/timelines/record"
          "{\"session_id\":\"s\",\"cursor_tok\":1,\"model\":\"m\",\"domain_tag\":1}")
        200)))

  attack-check!:
  (lambda (_final-st _doc)
    (let ((tl (%make-mock-timeline)))
      (cf-assert-eq!    "atk-no-tl-503" (%dispatch-code #f "POST" "/v1/timelines/save" "{\"path\":\"/tmp/ok\"}") 503)
      (cf-assert-eq!    "atk-dd-400"    (%dispatch-code tl "POST" "/v1/timelines/save" "{\"path\":\"/tmp/../escape\"}") 400)
      (cf-assert-eq!    "atk-empty-400" (%dispatch-code tl "POST" "/v1/timelines/record" "{\"session_id\":\"\",\"cursor_tok\":1,\"model\":\"m\",\"domain_tag\":1}") 400))))

(def (main . args)
  (conformance-funflow-main! ServerDeltaStrataTimelineSafetySpec. args))
