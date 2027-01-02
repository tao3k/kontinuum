;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `POST /v1/wavefront/subspace-plan`
;;; (`server/http-plane/features/microkernel-gateway/subspace-wavefront.ss`).
;;; Core continuation wavefront and oracle pruning live in
;;; `Runtime.residency` `(residency +subspace-wavefront)`.

(import :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export dispatch-subspace-wavefront-route)

(def (%wf-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable read-only IoC HTTP route: `POST /v1/wavefront/subspace-plan`.
;; Supports either single-branch `{"vocab_size":V,"hidden_dim":H,"syntax_ids":[...],"scope_ids":[...],"deny_ids":[...]}`
;; or multi-branch union `{"vocab_size":V,"hidden_dim":H,"branch_cands":[[...],[...]]}`.
(def (dispatch-subspace-wavefront-route (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "POST") (equal? path "/v1/wavefront/subspace-plan"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%wf-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((V  (rc-opt-exact-int j "vocab_size" 'invalid 1 +rc-max-u32+))
              (H  (rc-opt-exact-int j "hidden_dim" 'invalid 256 +rc-max-u32+))
              (has-bc? (hash-key? j "branch_cands"))
              (bc (hash-get j "branch_cands")))
          (if (or (rc-any-invalid? (list V H))
                  (not (fx= (fxand H 255) 0))
                  (and has-bc? (not (list? bc))))
            (%wf-json-resp #f 400 (hash ("error" "invalid-vocab-or-hidden-dim")))
            (if has-bc?
              (let-values (((ok? code u-or-e _offs stats) (coalesce-wavefront-subspaces V bc)))
                (if (not ok?)
                  (%wf-json-resp #f code u-or-e)
                  (let ((out (hash-copy stats)))
                    (hash-put! out "bpat_savings"
                               (compute-subspace-bpat-savings V (hash-get stats "union_count") H))
                    (%wf-json-resp #t 200 out))))
              (let ((syn     (hash-get j "syntax_ids"))
                    (scp     (hash-get j "scope_ids"))
                    (has-dn? (hash-key? j "deny_ids"))
                    (den     (hash-get j "deny_ids")))
                (if (and has-dn? (not (list? den)))
                  (%wf-json-resp #f 400 (hash ("error" "invalid-deny-ids")))
                  (let-values (((ok? code c-or-e rep)
                                (narrow-active-vocab-subspace V syn scope-ids: scp
                                                              deny-ids: (if has-dn? den '()))))
                    (if (not ok?)
                      (%wf-json-resp #f code c-or-e)
                      (let ((out (hash-copy rep)))
                        (hash-put! out "bpat_savings"
                                   (compute-subspace-bpat-savings V (hash-get rep "active_count") H))
                        (%wf-json-resp #t 200 out))))))))))))
   (else #f)))
