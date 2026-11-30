;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Thin POO-to-Core Adapter (`compiler/graph-kv-bridge/epoch-router.ss`):
;;; Zero duplicated logic: extracts fields from Marlin POO objects
;;; (`marlin.context.progressive-dispatch.v1`,
;;;  `marlin.search-evidence-reconcile-receipt.v1`) or plain alists and
;;; delegates 100% of Epoch CAS / Decoupled Consultation / Anti-LWW Writeback
;;; semantics to the pure-Gerbil true-SMP core (`./epoch-core.ss`).

(import :clan/poo/object
        "./epoch-core.ss")

(export (import: "./epoch-core.ss")
        epoch-ingest-marlin-dispatch!
        marlin-receipt->consultation-signals
        build-distilled-frontier-packet)

(def (poo-or-alist-ref obj key default)
  (cond
    ((and (object? obj) (.slot? obj key))
     (.ref obj key))
    ((and (list? obj) (assq key obj))
     => cdr)
    (else default)))

(def (normalize-task-item t)
  (if (object? t)
    `((property-id . ,(poo-or-alist-ref t 'property-id #f))
      (id . ,(poo-or-alist-ref t 'id #f))
      (title . ,(poo-or-alist-ref t 'title #f)))
    t))

(def (epoch-ingest-marlin-dispatch! (coord : shared-org-epoch-coordinator)
                                    dispatch-record
                                    (replace-backbone? : :boolean := #f))
  => :list
  (let* ((prog (poo-or-alist-ref dispatch-record 'progressive-org ""))
         (tasks (poo-or-alist-ref dispatch-record 'ready-tasks '()))
         (norm-tasks (if (list? tasks) (map normalize-task-item tasks) '())))
    (epoch-ingest-dispatch-alist!
      coord
      `((progressive-org . ,prog)
        (ready-tasks . ,norm-tasks))
      replace-backbone?)))

(def (receipt->alist rec)
  `((reusable-claims . ,(poo-or-alist-ref rec 'reusable-claims '()))
    (invalidated-claims . ,(poo-or-alist-ref rec 'invalidated-claims '()))
    (neg-expansions . ,(poo-or-alist-ref rec 'neg-expansions '()))
    (conflicts . ,(poo-or-alist-ref rec 'conflicts '()))))

(def (marlin-receipt->consultation-signals
       reconcile-receipt
       (capability : :symbol := 'structural-local)
       (requires-repo-context? : :boolean := #t)
       (distilled-packet-ready? : :boolean := #t)
       (evidence-vec #f)
       (defeaters '()))
  => consultation-signals
  (receipt-alist->consultation-signals
    (receipt->alist reconcile-receipt)
    capability
    requires-repo-context?
    distilled-packet-ready?
    evidence-vec
    defeaters))

(def (build-distilled-frontier-packet (coord : shared-org-epoch-coordinator)
                                      reconcile-receipt
                                      (capability : :symbol)
                                      (focus-slices : :list := '())
                                      (raw-bytes-override : :fixnum := 0)
                                      (open-frontiers : :list := '()))
  => distilled-frontier-packet
  (build-distilled-frontier-packet-from-alist
    coord
    (receipt->alist reconcile-receipt)
    capability
    focus-slices
    raw-bytes-override
    open-frontiers))
