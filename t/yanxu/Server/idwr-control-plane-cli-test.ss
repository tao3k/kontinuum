;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 36 Live Apple M2 Pro Unified Control-Plane CLI Test
;;; (`server/http-plane/features/delimited-gateway/cli.ss`, `REQ-IDWR-33`, `gxi -:p4`):
;;;   Drives `/status`, `/gemma`, `/fork`, `/park`, `/qwen`, `/hibernate`,
;;;   `/resume`, and `/quit` end-to-end across 2 OS processes (`Coordinator = 0 MB GPU`,
;;;   `active_big <= 1`)!

(import (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli
                 idwr-control-plane-cli-admitted?
                 run-idwr-control-plane-cli!))

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (run-phase36-tests!)
  ;; 1. Negative REQ-IDWR-33 formal contract gates
  (must (idwr-control-plane-cli-admitted? 7 1 1 1 1 1 0 1 0) "req33 valid lifecycle")
  (must (not (idwr-control-plane-cli-admitted? 7 0 1 1 1 1 0 1 0)) "req33 reject skip fork")
  (must (not (idwr-control-plane-cli-admitted? 7 1 1 1 0 1 0 1 0)) "req33 reject skip resume")
  (must (not (idwr-control-plane-cli-admitted? 7 1 1 1 1 1 0 0 0)) "req33 reject orphan worker")
  (displayln "P36_CONTRACT_REQ_IDWR_33_OK")

  (let* ((ckpt "/tmp/idwr_p36_cli_session.ckpt")
         (res (try
                (run-idwr-control-plane-cli! 19437
                  (list "/status"
                        "/gemma Explain sparse MoE slab virtualization"
                        "/fork Verify Formalized Systems Magic invariants across models"
                        "/park"
                        "/qwen Synthesize Qwen4-35B 40L + Cold PLE proof"
                        (string-append "/hibernate " ckpt)
                        (string-append "/resume " ckpt)
                        "/quit"))
                (finally
                  (with-catch void (lambda () (delete-file ckpt)))))))
    (displayln "  [cli-summary] cmds=" (cdr (assq 'commands-executed res))
               " fork=" (cdr (assq 'fork-ok res))
               " park=" (cdr (assq 'park-ok res))
               " hibernate=" (cdr (assq 'hibernate-ok res))
               " resume=" (cdr (assq 'resume-ok res))
               " max_active_big=" (cdr (assq 'max-active-big res))
               " worker_exit=" (cdr (assq 'worker-exit res))
               " nan=" (cdr (assq 'total-nan-inf res))
               " req33=" (cdr (assq 'req33-ok res)))
    (must (and (= (cdr (assq 'commands-executed res)) 8)
               (cdr (assq 'fork-ok res))
               (cdr (assq 'park-ok res))
               (cdr (assq 'hibernate-ok res))
               (cdr (assq 'resume-ok res))
               (= (cdr (assq 'max-active-big res)) 1)
               (= (cdr (assq 'worker-exit res)) 0)
               (= (cdr (assq 'total-nan-inf res)) 0)
               (cdr (assq 'req33-ok res))) "Phase 36 CLI lifecycle failed"))
  (displayln "\nHARNESS-OK"))

(run-phase36-tests!)
