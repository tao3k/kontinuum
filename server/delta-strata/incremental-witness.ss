;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `POST /v1/timelines/diff-snapshots`
;;; (`server/delta-strata/incremental-witness.ss`).
;;; Core WitnessTree dirty-cone patching and snapshot diff engine live in
;;; `Runtime.residency` `(residency +incremental-witness)`.

(import :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness)

(export dispatch-policy-incremental-proof-route)

(def (%inc-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable read-only IoC HTTP route: `POST /v1/timelines/diff-snapshots`.
(def (dispatch-policy-incremental-proof-route tl (method : :string) (path : :string) (body : :string)
                                              audit-cache: (audit-cache #f))
  (cond
   ((and (equal? method "POST") (equal? path "/v1/timelines/diff-snapshots"))
    (let ((j (tl-parse-json body)))
      (if (not j)
        (%inc-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let* ((lp (rc-opt-string j "left_path" 'invalid))
               (rp (rc-opt-string j "right_path" 'invalid))
               (dt (rc-opt-exact-int j "domain_tag" #f 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list lp rp dt))
                  (fx= (string-length lp) 0)
                  (fx= (string-length rp) 0))
            (%inc-json-resp #f 400 (hash ("error" "invalid-diff-snapshots-parameter")))
            (let ((sl (if (equal? lp "live") tl lp))
                  (sr (if (equal? rp "live") tl rp)))
              (let-values (((ok? code rep)
                            (diff-policy-timeline-snapshots
                              sl sr domain-tag: dt audit-cache: audit-cache)))
                (%inc-json-resp ok? code rep))))))))
   (else #f)))
