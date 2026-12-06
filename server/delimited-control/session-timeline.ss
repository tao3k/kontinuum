;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 44-46: Named Multi-Turn Session DAG Timelines, FNV-1a-Sealed Time-Travel
;;; Rewind, Non-Destructive Named Branching & Atomic On-Disk Persistence
;;; (`server/delimited-control/session-timeline.ss`, `REQ-IDWR-41..43`).
;;;   - Every turn seals an immutable FNV-1a Continuation Cut.
;;;   - `timeline-rewind!`: destructive rewind on active branch (`REQ-IDWR-41`).
;;;   - `timeline-save-disk!` / `timeline-load-disk!`: atomic `.tmp -> rename`
;;;     persistence with whole-DAG envelope FNV-1a seal + per-turn cut verification
;;;     (`REQ-IDWR-42`, backwards-compatible with v1 single-branch and v2 DAG).
;;;   - `timeline-branch!` / `timeline-checkout!` / `timeline-tree`: Git-like
;;;     non-destructive named DAG branching from any sealed turn, O(1) seal-verified
;;;     branch checkout, and lock-free DAG inspection (`REQ-IDWR-43`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/checkpoint)

(export
  idwr-session-rewind-admitted?
  idwr-session-persist-admitted?
  idwr-session-dag-branch-admitted?
  idwr-session-dag-merge-admitted?
  SessionTimelineStore.
  make-session-timeline-store
  timeline-step!
  timeline-rewind!
  timeline-branch!
  timeline-checkout!
  timeline-compare
  timeline-merge!
  timeline-multishot-compare-merge!
  timeline-tree
  timeline-save-disk!
  timeline-load-disk!
  timeline-session-count
  timeline-list-summary)

(def (idwr-session-rewind-admitted? sessions-n turns-before target-turn seal-ok
                                    cursor-match cross-branch-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-rewind-admitted
         sessions-n turns-before target-turn seal-ok cursor-match cross-branch-ok
         max-ab coord-gpu nan)))

(def (idwr-session-persist-admitted? turns-saved tamper-rej reload-seal cross-pid
                                     cursor-match cross-branch-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-persist-admitted
         turns-saved tamper-rej reload-seal cross-pid cursor-match cross-branch-ok
         max-ab coord-gpu nan)))

(def (idwr-session-dag-branch-admitted? branch-cnt src-preserved fork-seal fork-cur
                                        checkout-ok tree-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-dag-branch-admitted
         branch-cnt src-preserved fork-seal fork-cur checkout-ok tree-ok
         max-ab coord-gpu nan)))

(def (idwr-session-dag-merge-admitted? cmp-ok lca-turn dual-seals self-rej
                                       merge-rec synth-toks max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-dag-merge-admitted
         cmp-ok lca-turn dual-seals self-rej merge-rec synth-toks
         max-ab coord-gpu nan)))

(.def (SessionTimelineStore. self [EpistemicEngine.])
  engine-id:     'session-timeline-store
  role:          'delimited-session-dag-time-travel-store
  timelines-tbl: #f
  mtx:           #f)

(def (make-session-timeline-store)
  (.o (:: @ SessionTimelineStore.)
    timelines-tbl: (make-hash-table)
    mtx:           (make-mutex 'kont-session-timeline)))

(def (%make-cut-entry turn-idx slot model-id cursor-tok ntoks ple-lookups seed)
  (let* ((fields (list 1 slot cursor-tok ntoks turn-idx ple-lookups 0 seed))
         (seal   (continuation-cut-fnv1a-seal fields)))
    `((turn-idx    . ,turn-idx)
      (slot        . ,slot)
      (model-id    . ,model-id)
      (cursor-tok  . ,cursor-tok)
      (tokens      . ,ntoks)
      (ple-lookups . ,ple-lookups)
      (seed        . ,seed)
      (fields      . ,fields)
      (seal        . ,seal))))

(def (%verify-cut-seal entry)
  (let* ((fields (cdr (assq 'fields entry)))
         (stored (cdr (assq 'seal entry)))
         (calc   (continuation-cut-fnv1a-seal fields)))
    (= stored calc)))

(def (%valid-entry-alist? entry)
  (and (list? entry)
       (pair? (assq 'turn-idx entry))
       (pair? (assq 'slot entry))
       (pair? (assq 'model-id entry))
       (pair? (assq 'cursor-tok entry))
       (pair? (assq 'fields entry))
       (pair? (assq 'seal entry))
       (list? (cdr (assq 'fields entry)))
       (= (length (cdr (assq 'fields entry))) 8)
       (integer? (cdr (assq 'seal entry)))
       (%verify-cut-seal entry)))

(def (%make-branch-rec parent fork-turn entries)
  `((parent    . ,parent)
    (fork-turn . ,fork-turn)
    (entries   . ,entries)))

(def (%dag-active-branch dag) (cdr (assq 'active-branch dag)))
(def (%dag-branches dag)      (cdr (assq 'branches dag)))

(def (%dag-get-branch dag bname)
  (let ((p (assoc bname (%dag-branches dag))))
    (and p (cdr p))))

(def (%dag-put-branch dag bname brec new-active)
  (let* ((bs (%dag-branches dag))
         (filtered (let lp ((xs bs) (acc '()))
                     (cond ((null? xs) (reverse acc))
                           ((equal? (caar xs) bname) (lp (cdr xs) acc))
                           (else (lp (cdr xs) (cons (car xs) acc))))))
         (updated (cons (cons bname brec) filtered)))
    `((active-branch . ,new-active)
      (branches      . ,updated))))

(def (%empty-dag)
  `((active-branch . "main")
    (branches      . (("main" . ,(%make-branch-rec "" 0 '()))))))

(def (%slice-entries-to-turn entries target-turn)
  (let lp ((xs entries))
    (if (or (null? xs) (<= (cdr (assq 'turn-idx (car xs))) target-turn))
      xs
      (lp (cdr xs)))))

(def (timeline-step! store plane session-id slot model-id prompt max-toks)
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (or (hash-get tbl session-id) (%empty-dag))))
                  (mutex-unlock! mtx)
                  d)))
         (bname ( %dag-active-branch dag))
         (brec  (or (%dag-get-branch dag bname) (%make-branch-rec "" 0 '())))
         (hist  (cdr (assq 'entries brec)))
         (prev-cursor (and (pair? hist) (cdr (assq 'cursor-tok (car hist)))))
         (next-turn   (+ (length hist) 1))
         (res (with-idwr-control-plane plane
                (lambda ()
                  (idwr-eff-decode! plane prompt slot max-toks 6144 0 prev-cursor))))
         (cur (cdr (assq 'last-token-id res)))
         (nt  (cdr (assq 'total-tokens res)))
         (ple (cdr (assq 'total-ple-lookups res)))
         (seed (prompt->seed-token prompt))
         (entry (%make-cut-entry next-turn slot model-id cur nt ple seed)))
    (mutex-lock! mtx)
    (let* ((cur-dag  (or (hash-get tbl session-id) (%empty-dag)))
           (cur-brec (or (%dag-get-branch cur-dag bname) (%make-branch-rec "" 0 '())))
           (new-brec (%make-branch-rec (cdr (assq 'parent cur-brec))
                                       (cdr (assq 'fork-turn cur-brec))
                                       (cons entry (cdr (assq 'entries cur-brec)))))
           (new-dag  (%dag-put-branch cur-dag bname new-brec bname)))
      (hash-put! tbl session-id new-dag))
    (mutex-unlock! mtx)
    `((session-id     . ,session-id)
      (branch         . ,bname)
      (turn-idx       . ,next-turn)
      (model-id       . ,model-id)
      (cursor-tok     . ,cur)
      (tokens         . ,nt)
      (ple-lookups    . ,ple)
      (seal           . ,(cdr (assq 'seal entry)))
      (max-active-big . ,(unbox (.@ plane max-active-big-box))))))

(def (timeline-rewind! store plane session-id target-turn new-slot new-model prompt max-toks)
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (hash-get tbl session-id)))
                  (mutex-unlock! mtx)
                  d))))
    (if (not dag)
      #f
      (let* ((bname (%dag-active-branch dag))
             (brec  (%dag-get-branch dag bname))
             (hist  (if brec (cdr (assq 'entries brec)) '()))
             (cur-len (length hist)))
        (if (or (< target-turn 1) (> target-turn cur-len))
          #f
          (let* ((kept (%slice-entries-to-turn hist target-turn))
                 (target-entry (and (pair? kept) (car kept))))
            (if (or (not target-entry) (not (%verify-cut-seal target-entry)))
              #f
              (let* ((restored-cursor (cdr (assq 'cursor-tok target-entry)))
                     (old-model       (cdr (assq 'model-id target-entry)))
                     (res (with-idwr-control-plane plane
                            (lambda ()
                              (idwr-eff-decode! plane prompt new-slot max-toks 6144 0 restored-cursor))))
                     (bcur  (cdr (assq 'last-token-id res)))
                     (bnt   (cdr (assq 'total-tokens res)))
                     (bple  (cdr (assq 'total-ple-lookups res)))
                     (bturn (+ target-turn 1))
                     (bseed (prompt->seed-token prompt))
                     (bentry (%make-cut-entry bturn new-slot new-model bcur bnt bple bseed)))
                (mutex-lock! mtx)
                (let* ((cur-dag  (or (hash-get tbl session-id) dag))
                       (cur-brec (or (%dag-get-branch cur-dag bname) brec))
                       (new-brec (%make-branch-rec (cdr (assq 'parent cur-brec))
                                                   (cdr (assq 'fork-turn cur-brec))
                                                   (cons bentry kept)))
                       (new-dag  (%dag-put-branch cur-dag bname new-brec bname)))
                  (hash-put! tbl session-id new-dag))
                (mutex-unlock! mtx)
                `((session-id        . ,session-id)
                  (branch            . ,bname)
                  (turns-before      . ,cur-len)
                  (rewound-to-turn   . ,target-turn)
                  (restored-cursor   . ,restored-cursor)
                  (previous-model    . ,old-model)
                  (seal-verified     . #t)
                  (branch-turn       . ,bturn)
                  (branch-model      . ,new-model)
                  (branch-tokens     . ,bnt)
                  (branch-ple        . ,bple)
                  (branch-cursor     . ,bcur)
                  (branch-seal       . ,(cdr (assq 'seal bentry)))
                  (max-active-big    . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (timeline-branch! store plane session-id source-branch target-turn
                       new-branch new-slot new-model prompt max-toks)
  ;; Non-destructive Git-like DAG fork: preserves `source-branch` completely intact
  ;; while creating `new-branch` sharing sealed prefix `1..target-turn` and stepping
  ;; forward onto `new-model` from the exact verified `restored-cursor`.
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (hash-get tbl session-id)))
                  (mutex-unlock! mtx)
                  d))))
    (if (or (not dag)
            (not (string? new-branch))
            (= (string-length new-branch) 0)
            (%dag-get-branch dag new-branch))
      #f
      (let* ((src-name (if (and (string? source-branch) (> (string-length source-branch) 0))
                         source-branch
                         (%dag-active-branch dag)))
             (src-rec  (%dag-get-branch dag src-name))
             (src-hist (if src-rec (cdr (assq 'entries src-rec)) '()))
             (src-len  (length src-hist)))
        (if (or (not src-rec) (< target-turn 1) (> target-turn src-len))
          #f
          (let* ((kept (%slice-entries-to-turn src-hist target-turn))
                 (target-entry (and (pair? kept) (car kept))))
            (if (or (not target-entry) (not (%verify-cut-seal target-entry)))
              #f
              (let* ((restored-cursor (cdr (assq 'cursor-tok target-entry)))
                     (res (with-idwr-control-plane plane
                            (lambda ()
                              (idwr-eff-decode! plane prompt new-slot max-toks 6144 0 restored-cursor))))
                     (bcur  (cdr (assq 'last-token-id res)))
                     (bnt   (cdr (assq 'total-tokens res)))
                     (bple  (cdr (assq 'total-ple-lookups res)))
                     (bturn (+ target-turn 1))
                     (bseed (prompt->seed-token prompt))
                     (bentry (%make-cut-entry bturn new-slot new-model bcur bnt bple bseed))
                     (new-brec (%make-branch-rec src-name target-turn (cons bentry kept)))
                     (bcnt 0))
                (mutex-lock! mtx)
                (let* ((cur-dag (or (hash-get tbl session-id) dag))
                       (new-dag (%dag-put-branch cur-dag new-branch new-brec new-branch)))
                  (hash-put! tbl session-id new-dag)
                  (set! bcnt (length (%dag-branches new-dag))))
                (mutex-unlock! mtx)
                `((session-id             . ,session-id)
                  (source-branch          . ,src-name)
                  (source-turns-preserved . ,src-len)
                  (new-branch             . ,new-branch)
                  (fork-turn              . ,target-turn)
                  (restored-cursor        . ,restored-cursor)
                  (seal-verified          . #t)
                  (branch-turn            . ,bturn)
                  (branch-model           . ,new-model)
                  (branch-tokens          . ,bnt)
                  (branch-ple             . ,bple)
                  (branch-cursor          . ,bcur)
                  (branch-seal            . ,(cdr (assq 'seal bentry)))
                  (branch-count           . ,bcnt)
                  (max-active-big         . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (timeline-checkout! store session-id branch-name)
  ;; O(1) active-branch switch with fail-closed head FNV-1a seal verification.
  (let ((mtx (.@ store mtx))
        (tbl (.@ store timelines-tbl)))
    (mutex-lock! mtx)
    (let ((res
            (let ((dag (hash-get tbl session-id)))
              (if (not dag)
                #f
                (let ((brec (%dag-get-branch dag branch-name)))
                  (if (not brec)
                    #f
                    (let* ((entries (cdr (assq 'entries brec)))
                           (head    (and (pair? entries) (car entries))))
                      (if (or (not head) (not (%verify-cut-seal head)))
                        #f
                        (begin
                          (hash-put! tbl session-id
                                     `((active-branch . ,branch-name)
                                       (branches      . ,(%dag-branches dag))))
                          `((session-id    . ,session-id)
                            (active-branch . ,branch-name)
                            (turns         . ,(length entries))
                            (head-cursor   . ,(cdr (assq 'cursor-tok head)))
                            (head-model    . ,(cdr (assq 'model-id head)))
                            (head-seal     . ,(cdr (assq 'seal head)))
                            (seal-verified . #t)))))))))))
      (mutex-unlock! mtx)
      res)))

(def (timeline-tree store session-id)
  (let ((mtx (.@ store mtx))
        (tbl (.@ store timelines-tbl)))
    (mutex-lock! mtx)
    (let ((res
            (let ((dag (hash-get tbl session-id)))
              (if (not dag)
                #f
                (let* ((act (%dag-active-branch dag))
                       (bs  (%dag-branches dag))
                       (rows
                         (map (lambda (kv)
                                (let* ((nm   (car kv))
                                       (rec  (cdr kv))
                                       (ents (cdr (assq 'entries rec)))
                                       (head (and (pair? ents) (car ents))))
                                  (let ((mp (and head (assq 'merge-parent-branch head))))
                                    `((name          . ,nm)
                                      (parent        . ,(cdr (assq 'parent rec)))
                                      (fork-turn     . ,(cdr (assq 'fork-turn rec)))
                                      (merge-parent  . ,(if mp (cdr mp) ""))
                                      (active        . ,(equal? nm act))
                                      (turns         . ,(length ents))
                                      (latest-model  . ,(if head (cdr (assq 'model-id head)) ""))
                                      (latest-cursor . ,(if head (cdr (assq 'cursor-tok head)) 0))
                                      (latest-seal   . ,(if head (cdr (assq 'seal head)) 0))))))
                              bs)))
                  `((session-id    . ,session-id)
                    (active-branch . ,act)
                    (branch-count  . ,(length bs))
                    (branches      . ,rows)))))))
      (mutex-unlock! mtx)
      res)))

(def (%compute-lca-turn entries-a entries-b)
  ;; Cryptographic Lowest Common Ancestor turn: walks chronological prefixes
  ;; while turn-idx and FNV-1a Continuation Cut seal match identically.
  (let lp ((as (reverse entries-a)) (bs (reverse entries-b)) (lca 0))
    (if (or (null? as) (null? bs))
      lca
      (let ((a (car as)) (b (car bs)))
        (if (and (= (cdr (assq 'turn-idx a)) (cdr (assq 'turn-idx b)))
                 (= (cdr (assq 'seal a)) (cdr (assq 'seal b))))
          (lp (cdr as) (cdr bs) (cdr (assq 'turn-idx a)))
          lca)))))

(def (%branch-telemetry entries)
  (let lp ((xs entries) (toks 0) (ple 0))
    (if (null? xs)
      (let* ((head (and (pair? entries) (car entries)))
             (cnt  (length entries))
             (sc   (+ toks (* 2 ple) (* 10 cnt))))
        `((turns         . ,cnt)
          (total-tokens  . ,toks)
          (total-ple     . ,ple)
          (score         . ,sc)
          (latest-model  . ,(if head (cdr (assq 'model-id head)) ""))
          (latest-cursor . ,(if head (cdr (assq 'cursor-tok head)) 0))
          (latest-seal   . ,(if head (cdr (assq 'seal head)) 0))))
      (lp (cdr xs)
          (+ toks (cdr (assq 'tokens (car xs))))
          (+ ple  (cdr (assq 'ple-lookups (car xs))))))))

(def (timeline-compare store session-id branch-a branch-b)
  ;; Lock-free/mutex-scoped fail-closed counterfactual comparison across two distinct
  ;; branches: verifies both head FNV-1a seals, computes exact LCA turn & winner.
  (let ((mtx (.@ store mtx))
        (tbl (.@ store timelines-tbl)))
    (mutex-lock! mtx)
    (let ((res
            (let ((dag (hash-get tbl session-id)))
              (if (or (not dag) (equal? branch-a branch-b))
                #f
                (let ((ra (%dag-get-branch dag branch-a))
                      (rb (%dag-get-branch dag branch-b)))
                  (if (or (not ra) (not rb))
                    #f
                    (let* ((ea (cdr (assq 'entries ra)))
                           (eb (cdr (assq 'entries rb)))
                           (ha (and (pair? ea) (car ea)))
                           (hb (and (pair? eb) (car eb))))
                      (if (or (not ha) (not hb)
                              (not (%verify-cut-seal ha))
                              (not (%verify-cut-seal hb)))
                        #f
                        (let* ((lca    (%compute-lca-turn ea eb))
                               (ta     (%branch-telemetry ea))
                               (tb     (%branch-telemetry eb))
                               (sa     (cdr (assq 'score ta)))
                               (sb     (cdr (assq 'score tb)))
                               (winner (if (>= sb sa) branch-b branch-a)))
                          `((session-id          . ,session-id)
                            (branch-a            . ,branch-a)
                            (branch-b            . ,branch-b)
                            (lca-turn            . ,lca)
                            (dual-seals-verified . #t)
                            (branch-a-stats      . ,ta)
                            (branch-b-stats      . ,tb)
                            (recommended-winner  . ,winner)))))))))))
      (mutex-unlock! mtx)
      res)))

(def (timeline-merge! store plane session-id source-branch target-branch
                      new-slot new-model prompt max-toks)
  ;; Fail-closed epistemic DAG merge: rejects self-merge or unverified seals,
  ;; runs specialist synthesis from `source-branch` verified head cursor, and seals
  ;; a dual-parent merge Continuation Cut onto `target-branch` while preserving `source-branch`.
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (hash-get tbl session-id)))
                  (mutex-unlock! mtx)
                  d))))
    (if (or (not dag)
            (not (string? source-branch))
            (not (string? target-branch))
            (= (string-length source-branch) 0)
            (= (string-length target-branch) 0)
            (equal? source-branch target-branch))
      #f
      (let ((srec (%dag-get-branch dag source-branch))
            (trec (%dag-get-branch dag target-branch)))
        (if (or (not srec) (not trec))
          #f
          (let* ((sents (cdr (assq 'entries srec)))
                 (tents (cdr (assq 'entries trec)))
                 (shead (and (pair? sents) (car sents)))
                 (thead (and (pair? tents) (car tents))))
            (if (or (not shead) (not thead)
                    (not (%verify-cut-seal shead))
                    (not (%verify-cut-seal thead)))
              #f
              (let* ((lca       (%compute-lca-turn sents tents))
                     (src-cur   (cdr (assq 'cursor-tok shead)))
                     (src-seal  (cdr (assq 'seal shead)))
                     (tgt-seal  (cdr (assq 'seal thead)))
                     (mturn     (+ (length tents) 1))
                     (res (with-idwr-control-plane plane
                            (lambda ()
                              (idwr-eff-decode! plane prompt new-slot max-toks 6144 0 src-cur))))
                     (mcur  (cdr (assq 'last-token-id res)))
                     (mnt   (cdr (assq 'total-tokens res)))
                     (mple  (cdr (assq 'total-ple-lookups res)))
                     (mseed (bitwise-xor (prompt->seed-token prompt) (bitwise-and src-seal #xFFFF)))
                     (base  (%make-cut-entry mturn new-slot new-model mcur mnt mple mseed))
                     (mentry (append base
                                     `((merge-parent-branch . ,source-branch)
                                       (merge-parent-seal   . ,src-seal)
                                       (merge-parent-cursor . ,src-cur)))))
                (mutex-lock! mtx)
                (let* ((cur-dag  (or (hash-get tbl session-id) dag))
                       (cur-trec (or (%dag-get-branch cur-dag target-branch) trec))
                       (new-trec (%make-branch-rec (cdr (assq 'parent cur-trec))
                                                   (cdr (assq 'fork-turn cur-trec))
                                                   (cons mentry (cdr (assq 'entries cur-trec)))))
                       (new-dag  (%dag-put-branch cur-dag target-branch new-trec target-branch)))
                  (hash-put! tbl session-id new-dag))
                (mutex-unlock! mtx)
                `((session-id          . ,session-id)
                  (source-branch       . ,source-branch)
                  (target-branch       . ,target-branch)
                  (lca-turn            . ,lca)
                  (dual-seals-verified . #t)
                  (source-head-seal    . ,src-seal)
                  (target-prev-seal    . ,tgt-seal)
                  (merge-parent-branch . ,source-branch)
                  (merge-turn          . ,mturn)
                  (merge-model         . ,new-model)
                  (merge-tokens        . ,mnt)
                  (merge-ple           . ,mple)
                  (merge-cursor        . ,mcur)
                  (merge-seal          . ,(cdr (assq 'seal mentry)))
                  (max-active-big      . ,(unbox (.@ plane max-active-big-box))))))))))))

(def (timeline-multishot-compare-merge! store plane session-id source-branch target-turn
                                        branch-prefix prompt max-toks)
  ;; Native `:std/control` multi-shot delimited continuation (`with-epistemic-fork-scope`
  ;; + `promote-one-shot-continuation!`) under Single-Active-Big-MoE (`active_big <= 1`):
  ;;   1. Verifies base cut FNV-1a seal at `(source-branch, target-turn)`.
  ;;   2. Promotes one-shot continuation to COW multi-shot and explores BOTH
  ;;      `Gemma-4-26B` 30L and `Qwen4-35B` 40L + Cold PLE sequentially from exact `base-cursor`.
  ;;   3. Materializes both sealed DAG candidate branches without mutating `source-branch`.
  ;;   4. Runs `timeline-compare` (cryptographic LCA + epistemic scoring) and automatically
  ;;      invokes `timeline-merge!` to merge the winning candidate back into `source-branch`.
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (hash-get tbl session-id)))
                  (mutex-unlock! mtx)
                  d))))
    (if (not dag)
      #f
      (let* ((src-name (if (and (string? source-branch) (> (string-length source-branch) 0))
                         source-branch
                         (%dag-active-branch dag)))
             (src-rec  (%dag-get-branch dag src-name))
             (src-hist (if src-rec (cdr (assq 'entries src-rec)) '()))
             (src-len  (length src-hist))
             (b-gemma  (string-append branch-prefix "-gemma30l"))
             (b-qwen   (string-append branch-prefix "-qwen40l")))
        (if (or (not src-rec) (< target-turn 1) (> target-turn src-len)
                (%dag-get-branch dag b-gemma) (%dag-get-branch dag b-qwen))
          #f
          (let* ((kept (%slice-entries-to-turn src-hist target-turn))
                 (base-entry (and (pair? kept) (car kept))))
            (if (or (not base-entry) (not (%verify-cut-seal base-entry)))
              #f
              (let* ((base-cur (cdr (assq 'cursor-tok base-entry)))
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
                     (bturn (+ target-turn 1))
                     (seed  (prompt->seed-token prompt)))
                ;; Materialize both COW multi-shot candidate branches into DAG
                (mutex-lock! mtx)
                (let lp ((xs explored) (cur-dag (or (hash-get tbl session-id) dag)))
                  (if (null? xs)
                    (hash-put! tbl session-id cur-dag)
                    (let* ((cand   (caar xs))
                           (res    (cdar xs))
                           (bname  (list-ref cand 0))
                           (slot   (list-ref cand 1))
                           (mid    (list-ref cand 2))
                           (entry  (%make-cut-entry bturn slot mid
                                                    (cdr (assq 'last-token-id res))
                                                    (cdr (assq 'total-tokens res))
                                                    (cdr (assq 'total-ple-lookups res))
                                                    seed))
                           (brec   (%make-branch-rec src-name target-turn (cons entry kept))))
                      (lp (cdr xs) (%dag-put-branch cur-dag bname brec src-name)))))
                (mutex-unlock! mtx)
                ;; Automatic counterfactual compare + winning branch merge into `src-name`!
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
                          (max-active-big     . ,(unbox (.@ plane max-active-big-box))))))))))))))))

(def (timeline-session-count store)
  (let ((mtx (.@ store mtx))
        (tbl (.@ store timelines-tbl)))
    (mutex-lock! mtx)
    (let ((n (hash-length tbl)))
      (mutex-unlock! mtx)
      n)))

(def (timeline-list-summary store)
  (let ((mtx (.@ store mtx))
        (tbl (.@ store timelines-tbl)))
    (mutex-lock! mtx)
    (let ((rows (map (lambda (k)
                       (let* ((dag  (hash-get tbl k))
                              (act  (%dag-active-branch dag))
                              (brec (%dag-get-branch dag act))
                              (h    (if brec (cdr (assq 'entries brec)) '())))
                         (list k (length h)
                               (if (pair? h) (cdr (assq 'cursor-tok (car h))) 0))))
                     (hash-keys tbl))))
      (mutex-unlock! mtx)
      rows)))

(def (%fnv1a-string-seal s)
  (let ((n (string-length s)))
    (let lp ((i 0) (h #x811C9DC5))
      (if (>= i n)
        h
        (let* ((b (bitwise-and (char->integer (string-ref s i)) #xFF))
               (h2 (bitwise-and (* (bitwise-xor h b) #x01000193) #xFFFFFFFF)))
          (lp (+ i 1) h2))))))

(def (%timeline-envelope-seal payload)
  (%fnv1a-string-seal (with-output-to-string (lambda () (write payload)))))

(def (%valid-branch-kv? kv)
  (and (pair? kv)
       (string? (car kv))
       (> (string-length (car kv)) 0)
       (list? (cdr kv))
       (pair? (assq 'parent (cdr kv)))
       (pair? (assq 'fork-turn (cdr kv)))
       (pair? (assq 'entries (cdr kv)))
       (let ((ents (cdr (assq 'entries (cdr kv)))))
         (and (pair? ents) (andmap %valid-entry-alist? ents)))))

(def (timeline-save-disk! store session-id path)
  ;; Atomically persists the entire multi-branch session DAG wrapped in a
  ;; whole-DAG FNV-1a envelope seal (`.tmp` -> `rename-file`).
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (dag (begin
                (mutex-lock! mtx)
                (let ((d (hash-get tbl session-id)))
                  (mutex-unlock! mtx)
                  d))))
    (if (not dag)
      #f
      (let* ((act  (%dag-active-branch dag))
             (bs   (%dag-branches dag))
             (abrc (%dag-get-branch dag act))
             (aent (if abrc (cdr (assq 'entries abrc)) '())))
        (if (or (null? bs)
                (null? aent)
                (not (andmap %valid-branch-kv? bs)))
          #f
          (let* ((payload (list 'kont-idwr-session-dag-v2 session-id act bs))
                 (eseal   (%timeline-envelope-seal payload))
                 (tmp     (string-append path ".tmp"))
                 (rec     (list payload eseal)))
            (call-with-output-file (list path: tmp truncate: #t)
              (lambda (p) (write rec p) (newline p)))
            (rename-file tmp path)
            `((session-id    . ,session-id)
              (path          . ,path)
              (active-branch . ,act)
              (branch-count  . ,(length bs))
              (turns-saved   . ,(length aent))
              (latest-cursor . ,(cdr (assq 'cursor-tok (car aent))))
              (envelope-seal . ,eseal))))))))

(def (timeline-load-disk! store path (override-session-id #f))
  ;; Fail-closed loader supporting both v1 single-branch and v2 multi-branch DAG:
  ;; verifies envelope FNV-1a seal AND every turn cut seal across every branch.
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (let ((rec (call-with-input-file path read)))
        (if (and (list? rec)
                 (= (length rec) 2)
                 (list? (car rec))
                 (integer? (cadr rec)))
          (let* ((payload      (car rec))
                 (stored-eseal (cadr rec))
                 (calc-eseal   (%timeline-envelope-seal payload))
                 (tag          (and (pair? payload) (car payload))))
            (cond
             ((not (= stored-eseal calc-eseal)) #f)
             ;; v2 multi-branch DAG snapshot
             ((and (eq? tag 'kont-idwr-session-dag-v2)
                   (= (length payload) 4)
                   (string? (list-ref payload 1))
                   (string? (list-ref payload 2))
                   (pair? (list-ref payload 3)))
              (let* ((orig-sid   (list-ref payload 1))
                     (act        (list-ref payload 2))
                     (bs         (list-ref payload 3))
                     (target-sid (if (and (string? override-session-id)
                                          (> (string-length override-session-id) 0))
                                   override-session-id
                                   orig-sid))
                     (dag        `((active-branch . ,act) (branches . ,bs)))
                     (abrc       (%dag-get-branch dag act)))
                (if (and abrc (andmap %valid-branch-kv? bs))
                  (let ((aent (cdr (assq 'entries abrc)))
                        (mtx  (.@ store mtx))
                        (tbl  (.@ store timelines-tbl)))
                    (mutex-lock! mtx)
                    (hash-put! tbl target-sid dag)
                    (mutex-unlock! mtx)
                    `((session-id    . ,target-sid)
                      (active-branch . ,act)
                      (branch-count  . ,(length bs))
                      (turns-loaded  . ,(length aent))
                      (latest-cursor . ,(cdr (assq 'cursor-tok (car aent))))
                      (envelope-seal . ,stored-eseal)
                      (seal-verified . #t)))
                  #f)))
             ;; v1 backwards-compatible single-branch snapshot
             ((and (eq? tag 'kont-idwr-session-timeline-v1)
                   (= (length payload) 3)
                   (string? (list-ref payload 1))
                   (pair? (list-ref payload 2)))
              (let* ((orig-sid   (list-ref payload 1))
                     (entries    (list-ref payload 2))
                     (target-sid (if (and (string? override-session-id)
                                          (> (string-length override-session-id) 0))
                                   override-session-id
                                   orig-sid)))
                (if (andmap %valid-entry-alist? entries)
                  (let ((dag `((active-branch . "main")
                               (branches      . (("main" . ,(%make-branch-rec "" 0 entries))))))
                        (mtx (.@ store mtx))
                        (tbl (.@ store timelines-tbl)))
                    (mutex-lock! mtx)
                    (hash-put! tbl target-sid dag)
                    (mutex-unlock! mtx)
                    `((session-id    . ,target-sid)
                      (active-branch . "main")
                      (branch-count  . 1)
                      (turns-loaded  . ,(length entries))
                      (latest-cursor . ,(cdr (assq 'cursor-tok (car entries))))
                      (envelope-seal . ,stored-eseal)
                      (seal-verified . #t)))
                  #f)))
             (else #f)))
          #f)))))
