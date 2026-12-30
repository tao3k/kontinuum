;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Verification Suite: GPU-Grounded Bounded Thinking Budget Wire Fidelity,
;;; Origin-Guarded Rare-Atom Diversity Reserve, and Bounded Success Tiebreak.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector)

(export gpu-grounded-bounded-think-closure-test)

(def gpu-grounded-bounded-think-closure-test
  (test-suite "GPU-Grounded Bounded Think Closure, Wire Fidelity & Origin-Guarded Rare Reserve"

    (test-case "Explicit thinking_budget encodes disjointly and preserves >= 512 answer headroom"
      (for-each
        (lambda (b)
          (let ((wire (ect-encode-effort-wire 1 b)))
            (check wire => b)
            (let-values (((sym eb) (ect-decode-effort-wire wire)))
              (check sym => 0)
              (check eb => b)
              (check (>= (- 1536 eb) 512) => #t))))
        '(256 512 640 768)))

    (test-case "Origin-guarded rare-atom reserve blocks off-origin distraction while elevating same-origin rare match"
      (let* ((st (make-fresh-unified-org-fold-store))
             (mk-dom-a (lambda (id ts)
                         (make-ics-org-fold-document id "Update product attributes in admin" ts "2026-12-30" "t1" "svc|host-a" '("outcome_success")
                           (list (make-ics-org-fold-section id 0 "open_actions" "Products" '("Update product attributes in admin") '() '() "Opened actions")) 40)))
             (mk-bg    (lambda (id ts)
                         (make-ics-org-fold-document id "Archive log entry" ts "2026-12-30" "t1" "svc|host-c" '("outcome_success")
                           (list (make-ics-org-fold-section id 0 "archive" "Archive" '("Archive entry") '() '() "Archive")) 40)))
             (d-a-rare (make-ics-org-fold-document "a-save" "Save bulk update" 70 "2026-12-30" "t1" "svc|host-a" '("outcome_success")
                         (list (make-ics-org-fold-section "a-save" 0 "save_update" "Products" '("Message is added to queue") '() '() "Saved queue")) 40))
             (d-b-for  (make-ics-org-fold-document "b-foreign" "Post thread" 80 "2026-12-30" "t1" "svc|host-b" '("outcome_success")
                         (list (make-ics-org-fold-section "b-foreign" 0 "view_comments" "Forum" '("checkmark status") '() '() "checkmark")) 40)))
        (for-each (lambda (i) (ics-unified-org-fold-ingest-document! st (mk-dom-a (string-append "a-" (number->string i)) (* i 10)))) '(1 2 3 4 5))
        (for-each (lambda (i) (ics-unified-org-fold-ingest-document! st (mk-bg    (string-append "bg-" (number->string i)) (+ 100 (* i 10))))) '(1 2 3 4 5 6))
        (ics-unified-org-fold-ingest-document! st d-a-rare)
        (ics-unified-org-fold-ingest-document! st d-b-for)
        (let-values (((_rd rsecs _idf _phs _ancs _lin)
                      (org-fold-route-with-lineage st "\"Update product attributes\" in admin Save checkmark" top-docs: 4 top-secs: 5)))
          (check (and (member "a-save#0" (map car rsecs)) #t) => #t)
          (check (member "b-foreign#0" (map car rsecs)) => #f))))

    (test-case "Rare-atom reserve prefers outcome_success section over identical-atom failure section"
      (let* ((st (make-fresh-unified-org-fold-store))
             (mk-n (lambda (i)
                     (let ((id (string-append "noise-" (number->string i))))
                       (make-ics-org-fold-document id "Order standard workstation item" (+ 10 i) "2026-12-30" "t1" "portal|internal" '("outcome_success")
                         (list (make-ics-org-fold-section id 0 "open_catalog" "Catalog" '("Order standard workstation item") '() '() "")) 30))))
             (d-fail (make-ics-org-fold-document "fail-cfg" "Workstation task" 50 "2026-12-30" "t1" "portal|internal" '("outcome_failure")
                       (list (make-ics-org-fold-section "fail-cfg" 0 "apply_opt" "Config" '("Adobe Photoshop option") '() '() "")) 30))
             (d-pass (make-ics-org-fold-document "pass-cfg" "Workstation task" 60 "2026-12-30" "t1" "portal|internal" '("outcome_success")
                       (list (make-ics-org-fold-section "pass-cfg" 0 "apply_opt" "Config" '("Adobe Photoshop option") '() '() "")) 30)))
        (for-each (lambda (i) (ics-unified-org-fold-ingest-document! st (mk-n i))) '(1 2 3 4 5))
        (ics-unified-org-fold-ingest-document! st d-fail)
        (ics-unified-org-fold-ingest-document! st d-pass)
        (let-values (((_rd rsecs _idf _phs _ancs _lin)
                      (org-fold-route-with-lineage st "Order standard workstation item adding Adobe Photoshop" top-docs: 4 top-secs: 7)))
          (check (and (member "pass-cfg#0" (map car rsecs)) #t) => #t))))))
