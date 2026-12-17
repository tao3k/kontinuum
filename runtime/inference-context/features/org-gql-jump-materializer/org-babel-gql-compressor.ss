;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
;;;
;;; Full Org-Babel × ISO GQL Compressor facade re-exporting `org-babel-gql-compress-core`
;;; plus Orgize parser-verified `#+RESULTS:` upsert (`ics-org-babel-upsert-results-certified`).

(import (only-in :std/error exception->string)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 org-apply-edit
                 org-edit-upsert-babel-results)
        "./org-babel-gql-compress-core.ss")

(export
  (import: "./org-babel-gql-compress-core.ss")
  ics-org-babel-upsert-results-certified)

;; ============================================================================
;; 4. Tenant-Checked Orgize Parser-Verified `#+RESULTS:` Upsert (`OB-4a/4b`)
;; ============================================================================

(def (ics-org-babel-upsert-results-certified
       (org-text : :string)
       (block-name : :string)
       (body-text : :string)
       owner-tenant:  (owner-tenant #f)
       caller-tenant: (caller-tenant #f)
       thinking-text: (thinking-text #f))
  (cond
    ((not (ics-babel-tenant-compatible? owner-tenant caller-tenant))
     (values #f 'cross-tenant-babel-upsert-rejected org-text))
    ((string-empty? (string-trim block-name))
     (values #f 'empty-babel-block-name-rejected org-text))
    (else
     (with-catch
       (lambda (err) (values #f 'orgize-babel-upsert-failed (exception->string err)))
       (lambda ()
         (values #t 'babel-results-upserted
                 (org-apply-edit org-text
                                 (org-edit-upsert-babel-results
                                   block-name body-text thinking-text: thinking-text))))))))
