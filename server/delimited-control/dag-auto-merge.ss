;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 48-49 Modular Sibling: Multi-Shot Delimited-Continuation DAG Auto-Compare,
;;; `abort-current-continuation` Entropy Pruning, Live `SIGKILL` Crash Recovery &
;;; Epistemic Winner Auto-Merge (`server/delimited-control/dag-auto-merge.ss`,
;;; `REQ-IDWR-45..46`, auto-discovered by `dev/build-kontinuum.ss` via Yuanxu `.get`).
;;;   Composes 3 nested native `:std/control` prompts over `SessionTimelineStore.`:
;;;     1. Outer: `with-resilient-continuation-supervisor` (OS `SIGKILL` self-heal)
;;;     2. Middle: `with-pruned-epistemic-tree` / `with-epistemic-fork-scope`
;;;        (`promote-one-shot-continuation!` COW multi-shot under `active_big <= 1`)
;;;     3. Inner: `idwr-eff-prune-branch!` (`abort-current-continuation` budget prune)

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/session-timeline)

(export
  idwr-pruned-dag-automerge-admitted?
  timeline-multishot-compare-merge!
  timeline-pruned-multishot-auto-merge!)

(def (idwr-pruned-dag-automerge-admitted? explored pruned saved sigkill-rec
                                          winner-merged done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-pruned-dag-automerge-admitted
         explored pruned saved sigkill-rec winner-merged done-ok
         max-ab coord-gpu nan)))

(def (timeline-multishot-compare-merge! store plane session-id source-branch target-turn
                                        branch-prefix prompt max-toks)
  ;; Phase 48: 2-way COW multi-shot fork (`Gemma-4-26B` 30L vs `Qwen4-35B` 40L + Cold PLE)
  ;; under `active_big <= 1`, materializing both sealed branches, running LCA compare,
  ;; and automatically merging the epistemic winner back into `source-branch`.
  (let* ((b-gemma (string-append branch-prefix "-gemma30l"))
         (b-qwen  (string-append branch-prefix "-qwen40l"))
         (pf      (timeline-fork-prefix store session-id source-branch target-turn
                                        (list b-gemma b-qwen))))
    (if (not pf)
      #f
      (let* ((src-name (cdr (assq 'src-name pf)))
             (kept     (cdr (assq 'kept pf)))
             (base-cur (cdr (assq 'base-cursor pf)))
             (cands    (list (list b-gemma 1 "gemma-4-26b-a4b")
                             (list b-qwen  2 "qwen4-35b-a3b")))
             (explored
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let* ((cand (idwr-eff-fork-epistemic! plane cands))
                              (slot (list-ref cand 1)))
                         (idwr-eff-decode! plane prompt slot max-toks 6144 0 base-cur)))))))
             (seed (prompt->seed-token prompt)))
        (for-each
          (lambda (item)
            (let ((cand (car item))
                  (res  (cdr item)))
              (timeline-install-branch-cut!
                store session-id src-name target-turn
                (list-ref cand 0) (list-ref cand 1) (list-ref cand 2)
                kept
                (cdr (assq 'last-token-id res))
                (cdr (assq 'total-tokens res))
                (cdr (assq 'total-ple-lookups res))
                seed)))
          explored)
        (let ((cmp (timeline-compare store session-id b-gemma b-qwen)))
          (if (not cmp)
            #f
            (let* ((winner    (cdr (assq 'recommended-winner cmp)))
                   (win-slot  (if (equal? winner b-qwen) 2 1))
                   (win-model (if (equal? winner b-qwen) "qwen4-35b-a3b" "gemma-4-26b-a4b"))
                   (mrg (timeline-merge! store plane session-id winner src-name
                                         win-slot win-model
                                         (string-append "Auto-merge winner " winner ": " prompt)
                                         max-toks)))
              (if (not mrg)
                #f
                `((session-id         . ,session-id)
                  (source-branch      . ,src-name)
                  (branch-gemma       . ,b-gemma)
                  (branch-qwen        . ,b-qwen)
                  (multishot-promoted . ,(= 1 (unbox (.@ plane multishot-promoted-box))))
                  (lca-turn           . ,(cdr (assq 'lca-turn cmp)))
                  (score-gemma        . ,(cdr (assq 'score (cdr (assq 'branch-a-stats cmp)))))
                  (score-qwen         . ,(cdr (assq 'score (cdr (assq 'branch-b-stats cmp)))))
                  (winner-branch      . ,winner)
                  (merged-into        . ,src-name)
                  (merge-turn         . ,(cdr (assq 'merge-turn mrg)))
                  (merge-tokens       . ,(cdr (assq 'merge-tokens mrg)))
                  (merge-ple          . ,(cdr (assq 'merge-ple mrg)))
                  (merge-seal         . ,(cdr (assq 'merge-seal mrg)))
                  (max-active-big     . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (timeline-pruned-multishot-auto-merge! store plane eng session-id source-branch
                                            target-turn branch-prefix prompt probe-toks
                                            full-toks on-event!)
  ;; Phase 49 (`REQ-IDWR-46`): 3-layer nested native `:std/control` prompts:
  ;;   Outer `with-resilient-continuation-supervisor` (OS `SIGKILL` crash self-heal)
  ;;   -> Middle `with-pruned-epistemic-tree` (COW multi-shot 3-way exploration)
  ;;   -> Inner `idwr-eff-prune-branch!` (`abort-current-continuation` entropy prune)
  ;; Materializes surviving branches into `store`, runs LCA compare, and auto-merges
  ;; the epistemic winner into `source-branch` while streaming structured events via `on-event!`.
  (let* ((b-gemma  (string-append branch-prefix "-gemma30l"))
         (b-pruned (string-append branch-prefix "-pruned"))
         (b-qwen   (string-append branch-prefix "-qwen40l"))
         (pf       (timeline-fork-prefix store session-id source-branch target-turn
                                         (list b-gemma b-qwen))))
    (if (not pf)
      #f
      (let* ((src-name (cdr (assq 'src-name pf)))
             (kept     (cdr (assq 'kept pf)))
             (seed     (prompt->seed-token prompt))
             (prune-sv (max 4 full-toks))
             (cands    (list (list b-gemma  1 "gemma-4-26b-a4b" full-toks #f)
                             (list b-pruned 1 "gemma-4-26b-a4b" (+ full-toks probe-toks) #t)
                             (list b-qwen   2 "qwen4-35b-a3b"   full-toks #f)))
             (_explored
               (with-resilient-continuation-supervisor eng
                 (lambda ()
                   (with-pruned-epistemic-tree eng
                     (lambda ()
                       (let* ((cand   (idwr-eff-branch-choice! eng cands))
                              (bname  (list-ref cand 0))
                              (slot   (list-ref cand 1))
                              (mid    (list-ref cand 2))
                              (ntoks  (list-ref cand 3))
                              (prune? (list-ref cand 4)))
                         (if prune?
                           (begin
                             (idwr-eff-resilient-decode! eng prompt slot probe-toks 6144)
                             (when on-event!
                               (on-event! 'branch-pruned
                                          `((branch       . ,bname)
                                            (probe-tokens . ,probe-toks)
                                            (saved-tokens . ,prune-sv))))
                             (idwr-eff-prune-branch! eng prune-sv 'low-entropy-confidence))
                           (let ((res (idwr-eff-resilient-decode! eng prompt slot ntoks 6144)))
                             (timeline-install-branch-cut!
                               store session-id src-name target-turn
                               bname slot mid kept
                               (cdr (assq 'last-token-id res))
                               (cdr (assq 'total-tokens res))
                               (cdr (assq 'total-ple-lookups res))
                               seed)
                             (when on-event!
                               (on-event! 'branch-complete
                                          `((branch      . ,bname)
                                            (model       . ,mid)
                                            (tokens      . ,(cdr (assq 'total-tokens res)))
                                            (ple-lookups . ,(cdr (assq 'total-ple-lookups res))))))
                             res)))))))))
        (let ((cmp (timeline-compare store session-id b-gemma b-qwen)))
          (if (not cmp)
            #f
            (let* ((winner    (cdr (assq 'recommended-winner cmp)))
                   (lca       (cdr (assq 'lca-turn cmp)))
                   (sc-gemma  (cdr (assq 'score (cdr (assq 'branch-a-stats cmp)))))
                   (sc-qwen   (cdr (assq 'score (cdr (assq 'branch-b-stats cmp)))))
                   (win-slot  (if (equal? winner b-qwen) 2 1))
                   (win-model (if (equal? winner b-qwen) "qwen4-35b-a3b" "gemma-4-26b-a4b")))
              (when on-event!
                (on-event! 'compare-winner
                           `((lca-turn    . ,lca)
                             (score-gemma . ,sc-gemma)
                             (score-qwen  . ,sc-qwen)
                             (winner      . ,winner))))
              (let ((mrg (timeline-merge! store plane session-id winner src-name
                                          win-slot win-model
                                          (string-append "Pruned auto-merge winner " winner ": " prompt)
                                          full-toks)))
                (if (not mrg)
                  #f
                  `((session-id        . ,session-id)
                    (source-branch     . ,src-name)
                    (branches-explored . ,(unbox (.@ eng branches-explored-box)))
                    (branches-pruned   . ,(unbox (.@ eng branches-pruned-box)))
                    (tokens-saved      . ,(unbox (.@ eng tokens-saved-box)))
                    (sigkill-recovered . ,(unbox (.@ eng crashes-recovered-box)))
                    (lca-turn          . ,lca)
                    (score-gemma       . ,sc-gemma)
                    (score-qwen        . ,sc-qwen)
                    (winner-branch     . ,winner)
                    (merged-into       . ,src-name)
                    (merge-turn        . ,(cdr (assq 'merge-turn mrg)))
                    (merge-tokens      . ,(cdr (assq 'merge-tokens mrg)))
                    (merge-ple         . ,(cdr (assq 'merge-ple mrg)))
                    (merge-seal        . ,(cdr (assq 'merge-seal mrg)))
                    (max-active-big    . ,(unbox (.@ plane max-active-big-box)))))))))))))
