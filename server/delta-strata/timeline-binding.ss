;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/timelines/*`
;;; (`server/delta-strata/timeline-binding.ss`).
;;; Core atomic FNV-64 policy-bound timeline engine lives in
;;; `Runtime.residency` `(residency +policy-timeline)`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export dispatch-policy-timeline-route)

(def (%tl-resp (ok? : :boolean) (code : :fixnum) payload)
  (let ((body (if (hash-table? payload)
                (begin (hash-put! payload "ok" ok?) payload)
                (let ((h (make-hash-table)))
                  (hash-put! h "ok" ok?)
                  (hash-put! h (if ok? "result" "error")
                             (if (symbol? payload) (symbol->string payload) payload))
                  h))))
    (values code "application/json" (tl-to-json body))))

;; Composable IoC HTTP router for `/v1/timelines/*`.
(def (dispatch-policy-timeline-route tl cp (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/timelines"))
    (%tl-resp #t 200 (.call tl .summary)))
   ((and (equal? method "POST") (equal? path "/v1/timelines/record"))
    (let* ((j    (tl-parse-json body))
           (sid  (rc-opt-string j "session_id" 'invalid))
           (ctok (rc-opt-exact-int j "cursor_tok" 'invalid 0 +rc-max-u32+))
           (mdl  (rc-opt-string j "model" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (kvt  (rc-opt-string j "kv_tier" "fp32"))
           (cut  (rc-opt-exact-int j "idwr_cut_seal" 0 0 +rc-max-u64+)))
      (if (rc-any-invalid? (list sid ctok mdl dtag kvt cut))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .record-turn! sid ctok mdl dtag cp
                             kv-tier: kvt
                             idwr-cut-seal: cut)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/rewind"))
    (let* ((j     (tl-parse-json body))
           (sid   (rc-opt-string j "session_id" 'invalid))
           (tturn (rc-opt-exact-int j "target_turn" 'invalid 0 +rc-max-u32+))
           (dtag  (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (tmdl  (rc-opt-string j "target_model" #f))
           (tkvt  (rc-opt-string j "target_kv_tier" #f))
           (xpol? (rc-opt-bool j "allow_cross_policy" #f)))
      (if (rc-any-invalid? (list sid tturn dtag tmdl tkvt xpol?))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .rewind! sid tturn dtag cp
                             target-model-spec: tmdl
                             target-kv-tier: tkvt
                             allow-cross-policy?: xpol?)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/fork"))
    (let* ((j    (tl-parse-json body))
           (ss   (rc-opt-string j "src_session" 'invalid))
           (at   (rc-opt-exact-int j "at_turn" 'invalid 0 +rc-max-u32+))
           (ds   (rc-opt-string j "dst_session" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+)))
      (if (rc-any-invalid? (list ss at ds dtag))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res) (.call tl .fork-branch! ss at ds dtag)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/merge"))
    (let* ((j     (tl-parse-json body))
           (ts    (rc-opt-string j "target_session" 'invalid))
           (ls    (rc-opt-string j "left_session" 'invalid))
           (rs    (rc-opt-string j "right_session" 'invalid))
           (dtag  (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (wcur  (rc-opt-exact-int j "winner_cursor" #f 0 +rc-max-u32+))
           (tkvt  (rc-opt-string j "target_kv_tier" #f))
           (xpol? (rc-opt-bool j "allow_cross_policy" #f))
           (mat?  (rc-opt-bool j "materialize" #f)))
      (if (rc-any-invalid? (list ts ls rs dtag wcur tkvt xpol? mat?))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .merge-branches! ts ls rs dtag cp
                             winner-cursor: wcur
                             target-kv-tier: tkvt
                             allow-cross-policy?: xpol?
                             materialize?: mat?)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/save"))
    (let* ((j   (tl-parse-json body))
           (dir (rc-opt-string j "path" 'invalid)))
      (if (eq? dir 'invalid)
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .save-disk! dir)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/load"))
    (let* ((j   (tl-parse-json body))
           (dir (rc-opt-string j "path" 'invalid)))
      (if (eq? dir 'invalid)
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .load-disk! dir)))
          (%tl-resp ok? code res)))))
   (else #f)))
