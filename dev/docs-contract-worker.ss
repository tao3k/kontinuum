#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent Warm Org-SDD / Org-Contract Worker (`dev/docs-contract-worker.ss`):
;;;   Imports `orgize` & `verify-docs-contracts` ONCE at worker startup and serves
;;;   arbitrary S-expression verification requests over stdin/stdout so FunFlow's
;;;   Actor-Fanout frontier amortizes cold import overhead across all 18+ DAG nodes.

(import :tao3k/kontinuum/dev/verify-docs-contracts
        :tao3k/kontinuum/t/yanxu/Docs/org-contract-adversarial-test)

(export main)

(def (handle-req req)
  (let ((op  (car req))
        (arg (cadr req))
        (out (open-output-string)))
    (with-catch
      (lambda (exn)
        (let ((err (open-output-string)))
          (display-exception exn err)
          (list 'fail (get-output-string err))))
      (lambda ()
        (parameterize ((current-output-port out))
          (case op
            ((graph-only)
             (let-values (((nf ni np) (verify-sdd-parent-edges! "docs")))
               (displayln "SDD_GRAPH_OK files=" nf " unique_ids=" ni " parent_edges=" np))
             (let-values (((cp cr ns) (verify-sysml-bindings! "docs" ".")))
               (displayln "SYSML_TRACE_OK sysml_files=" ns " bound_packages=" cp " bound_reqs=" cr))
             (when (file-exists? "docs/designs")
               (let-values (((cl ca) (verify-active-file-links! "docs/designs")))
                 (displayln "ACTIVE_LINKS_OK checked_links=" cl " checked_anchors=" ca)))
             (displayln "DOCS_CONTRACTS_VERIFIED_OK"))
            ((contract-file)
             (let-values (((nfiles nevals _) (verify-single-org-file! arg)))
               (displayln "ORG_CONTRACT_FILE_OK file=" arg " files=" nfiles " evaluations=" nevals)
               (displayln "DOCS_CONTRACTS_VERIFIED_OK")))
            ((adversarial-shard)
             (run-org-adversarial-shard! arg))
            (else (error "Unknown docs worker op" op))))
        (list 'ok (get-output-string out))))))

(def (main . _args)
  (let ((in  (current-input-port))
        (out (current-output-port)))
    (write '(worker-ready) out)
    (newline out)
    (force-output out)
    (let loop ()
      (let ((req (read in)))
        (unless (eof-object? req)
          (let ((reply (handle-req req)))
            (write reply out)
            (newline out)
            (force-output out)
            (loop)))))))
