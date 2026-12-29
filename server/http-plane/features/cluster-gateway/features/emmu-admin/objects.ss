;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: EmmuAdmin
;;; (`server/http-plane/features/cluster-gateway/features/emmu-admin/objects.ss`).
;;;
;;; Canonical Yuanxu Feature owning `/v1/8d/emmu/{fork,park,recall,compact,feedback,super32-prune}`
;;; directly inside the Feature triad (ZERO redundant `adapter.ss` stacking).

(export emmu-admin-handle-route!
        FeatureExports
        EnableFeature)

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state)

(declare (block) (standard-bindings) (extended-bindings))

(def (%emmu-req-key a k)
  (let ((p (assoc k a)))
    (if p (cdr p) (error "emmu-admin missing key" k))))

(def (emmu-admin-handle-route! gw rl obj req-dom)
  (cond
   ((http-rl-match? rl "POST" "/v1/8d/emmu/fork")
    (let* ((psid (http-json-extract-str obj "parent_session_id" "default-8d-session"))
           (csid (http-json-extract-str obj "child_session_id" "fork-8d-session")))
      (if (not (and (mesh-gateway-id-safe? psid) (mesh-gateway-id-safe? csid)))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-fork-session! (.@ gw emmu-cache) psid csid req-dom))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("child_session_id"       . ,(%emmu-req-key res 'child-session))
                  ("slot_idx"               . ,(%emmu-req-key res 'slot-idx))
                  ("epoch_gen"              . ,(%emmu-req-key res 'epoch-gen))
                  ("parent_cap_gen"         . ,(%emmu-req-key res 'parent-cap-gen))
                  ("h_spine"                . ,(%emmu-req-key res 'h-spine-hex))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/park")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-park-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("phase"                  . "symbolic")
                  ("dedup_hits"             . ,(%emmu-req-key res 'dedup-hits))
                  ("dedup_saved_bytes"      . ,(%emmu-req-key res 'dedup-saved-bytes))
                  ("live_entries"           . ,(%emmu-req-key res 'live-entries))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/recall")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-recall-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("phase"                  . "liquid")
                  ("restore_syscalls"       . ,(%emmu-req-key res 'restore-syscalls))
                  ("h_spine"                . ,(%emmu-req-key res 'h-spine-hex))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/compact")
    (let ((sid (http-json-extract-str obj "retract_session_id" "fork-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-compact-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                . #t)
                  ("cache_engine"      . "emmu-cache")
                  ("generation"        . ,(%emmu-req-key res 'generation))
                  ("live_entries"      . ,(%emmu-req-key res 'live-entries))
                  ("retracted_entries" . ,(%emmu-req-key res 'retracted-entries)))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/feedback")
    (let* ((sid (http-json-extract-str obj "session_id" "default-8d-session"))
           (vrd (http-json-extract-str obj "verdict" "absorb")))
      (cond
       ((not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id")))))
       ((not (mesh-gateway-verdict-valid? vrd))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_feedback_verdict")))))
       (else
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda ()
                        (if (string=? vrd "reject")
                          (emmu-feedback-reject-rollback! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom)
                          (emmu-feedback-absorb! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom)))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (if (string=? (%emmu-req-key res 'verdict) "reject")
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("verdict"                . "reject")
                    ("dred_epoch"             . ,(%emmu-req-key res 'dred-epoch))
                    ("firewall_rollbacks"     . ,(%emmu-req-key res 'firewall-rollbacks))
                    ("restore_syscalls"       . ,(%emmu-req-key res 'restore-syscalls))
                    ("restored_h_spine"       . ,(%emmu-req-key res 'restored-h-spine-hex))
                    ("emmu_cache_native_only" . 1)))
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("verdict"                . "absorb")
                    ("epoch_gen"              . ,(%emmu-req-key res 'epoch-gen))
                    ("anchor_unique"          . ,(%emmu-req-key res 'anchor-unique))
                    ("novel_unique"           . ,(%emmu-req-key res 'novel-unique))
                    ("disk_gguf_reads"        . 0)
                    ("h_spine"                . ,(%emmu-req-key res 'h-spine-hex))
                    ("emmu_cache_native_only" . 1)))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res))))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/super32-prune")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-feedback-super32-prune! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom 0.0))))
               (code (%emmu-req-key res 'status)))
          (if (%emmu-req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("scanned"                . ,(%emmu-req-key res 'scanned))
                  ("eligible"               . ,(%emmu-req-key res 'eligible))
                  ("kept"                   . ,(%emmu-req-key res 'kept))
                  ("pruned"                 . ,(%emmu-req-key res 'pruned))
                  ("sink_local_kept"        . ,(%emmu-req-key res 'sink-local-kept))
                  ("iso_excluded"           . ,(%emmu-req-key res 'iso-excluded))
                  ("neon_scalar_parity"     . ,(%emmu-req-key res 'neon-scalar-parity))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   (else #f)))

(def FeatureExports
  (.o (feature := 'emmu-admin)
      (owner-module := 'idwr-mesh)
      (summary := "EMMU cache/feedback HTTP admin route feature (/v1/8d/emmu/{fork,park,recall,compact,feedback,super32-prune})")
      (handle-route! := emmu-admin-handle-route!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (emmu-admin := FeatureExports)))
