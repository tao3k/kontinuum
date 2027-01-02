;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-store
;;; Feature:   Lock-free `SessionTimelineStore.` lifecycle on Gerbil
;;;            `:std/sync/concurrent` (`ConcurrentTable`) & `:std/sync/atomic`,
;;;            exact-once atomic close fence, wait-free telemetry counters,
;;;            optimistic head-signature CAS TOCTOU firewall across
;;;            step/rewind/branch/merge, and fail-closed branch queries & updates.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO mutexes.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-dag
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-persistence)

(export
  SessionTimelineStore.
  make-session-timeline-store
  timeline-store-closed?
  timeline-store-close!
  timeline-store-telemetry-alist
  timeline-store-commit-step-entry!
  timeline-store-commit-branch-rec!
  timeline-step!
  timeline-rewind!
  timeline-branch!
  timeline-checkout!
  timeline-compare
  timeline-merge!
  timeline-fork-prefix
  timeline-install-branch-cut!
  timeline-tree
  timeline-session-count
  timeline-list-summary
  timeline-dag-snapshot
  timeline-set-branch-entries!)

(.def (SessionTimelineStore. self [EpistemicEngine.])
  engine-id:            'session-timeline-store
  role:                 'delimited-session-dag-time-travel-store
  timelines-tbl:        #f
  keys-box:             #f
  mtx:                  #f
  closed-box:           #f
  head-rev-box:         #f
  commits-box:          #f
  toctou-conflicts-box: #f
  seal-rejects-box:     #f
  disk-saves-box:       #f
  disk-loads-box:       #f)

(def (%timeline-record-key! store sid)
  (let ((kb (.@ store keys-box)))
    (let cas ()
      (let ((cur (:- (atomic-box-ref kb (memory-order acquire)) :list)))
        (unless (member sid cur)
          (let ((nxt (cons sid cur)))
            (unless (eq? (atomic-box-compare-and-swap! kb cur nxt (memory-order acquire-release)) cur)
              (cas))))))))

(def (make-session-timeline-store)
  ;; Eagerly materialize all POO slots at construction time so concurrent
  ;; Actor-Fanout actors never race on lazy slot initialization.
  (let ((store (.o (:: @ SessionTimelineStore.)
                 timelines-tbl:        (make-concurrent-table 64 equal? equal?-hash)
                 keys-box:             (make-atomic-box '())
                 mtx:                  #f
                 closed-box:           (make-atomic-fxbox 0)
                 head-rev-box:         (make-atomic-fxbox 0)
                 commits-box:          (make-atomic-fxbox 0)
                 toctou-conflicts-box: (make-atomic-fxbox 0)
                 seal-rejects-box:     (make-atomic-fxbox 0)
                 disk-saves-box:       (make-atomic-fxbox 0)
                 disk-loads-box:       (make-atomic-fxbox 0))))
    (.@ store timelines-tbl)
    (.@ store keys-box)
    (.@ store mtx)
    (.@ store closed-box)
    (.@ store head-rev-box)
    (.@ store commits-box)
    (.@ store toctou-conflicts-box)
    (.@ store seal-rejects-box)
    (.@ store disk-saves-box)
    (.@ store disk-loads-box)
    store))

(def (timeline-store-closed? store)
  (let ((cb (.@ store closed-box)))
    (and cb (fx= (atomic-fxbox-ref cb 'acquire) 1))))

;; Exact-once atomic CAS close fence (returns #t on the winning transition only).
(def (timeline-store-close! store)
  (let ((cb (.@ store closed-box)))
    (if (not cb)
      #f
      (let ((prev (atomic-fxbox-compare-and-swap! cb 0 1 'acquire-release)))
        (fx= prev 0)))))

(def (%bump-box! box)
  (when box (atomic-fxbox-fetch-add! box 1 'acquire-release)))

(def (timeline-store-telemetry-alist store)
  (let ((rd (lambda (b) (if b (atomic-fxbox-ref b 'acquire) 0))))
    `((closed           . ,(timeline-store-closed? store))
      (sessions         . ,(timeline-session-count store))
      (head-revision    . ,(rd (.@ store head-rev-box)))
      (commits          . ,(rd (.@ store commits-box)))
      (toctou-conflicts . ,(rd (.@ store toctou-conflicts-box)))
      (seal-rejections  . ,(rd (.@ store seal-rejects-box)))
      (disk-saves       . ,(rd (.@ store disk-saves-box)))
      (disk-loads       . ,(rd (.@ store disk-loads-box)))
      (atomic-tmp-nonce . ,(timeline-atomic-tmp-nonce)))))

;; Optimistic head-signature CAS step commit on lock-free `ConcurrentTable`.
(def (timeline-store-commit-step-entry! store session-id bname expected-sig entry)
  (cond
   ((timeline-store-closed? store) #f)
   ((not (timeline-verify-cut-seal entry))
    (%bump-box! (.@ store seal-rejects-box))
    #f)
   (else
    (let ((tbl (.@ store timelines-tbl))
          (status 'closed))
      (concurrent-table-update! tbl session-id
        (lambda (existed? old)
          (if (timeline-store-closed? store)
            (begin (set! status 'closed) (if existed? old #f))
            (let* ((cur-dag  (if (and existed? old) old (timeline-empty-dag)))
                   (cur-brec (or (timeline-dag-get-branch cur-dag bname)
                                 (timeline-make-branch-rec "" 0 '()))))
              (if (not (timeline-head-signature-matches? expected-sig cur-brec))
                (begin (set! status 'conflict) (if existed? old #f))
                (let* ((new-brec (timeline-make-branch-rec
                                   (cdr (assq 'parent cur-brec))
                                   (cdr (assq 'fork-turn cur-brec))
                                   (cons entry (cdr (assq 'entries cur-brec)))))
                       (new-dag  (timeline-dag-put-branch cur-dag bname new-brec bname)))
                  (set! status 'ok)
                  new-dag))))))
      (case status
        ((ok)
         (%timeline-record-key! store session-id)
         (%bump-box! (.@ store head-rev-box))
         (%bump-box! (.@ store commits-box))
         #t)
        ((conflict)
         (%bump-box! (.@ store toctou-conflicts-box))
         #f)
        (else #f))))))

;; Non-clobbering branch installation on lock-free `ConcurrentTable`.
(def (timeline-store-commit-branch-rec! store session-id new-branch new-brec activate?)
  (cond
   ((or (timeline-store-closed? store)
        (not (string? new-branch))
        (= (string-length new-branch) 0))
    #f)
   ((not (timeline-valid-branch-kv? (cons new-branch new-brec)))
    (%bump-box! (.@ store seal-rejects-box))
    #f)
   (else
    (let ((tbl (.@ store timelines-tbl))
          (status 'closed)
          (out-len #f))
      (concurrent-table-update! tbl session-id
        (lambda (existed? old)
          (if (timeline-store-closed? store)
            (begin (set! status 'closed) (if existed? old #f))
            (let ((cur-dag (if (and existed? old) old (timeline-empty-dag))))
              (if (timeline-dag-get-branch cur-dag new-branch)
                (begin (set! status 'conflict) (if existed? old #f))
                (let* ((next-act (if activate? new-branch (timeline-dag-active-branch cur-dag)))
                       (new-dag  (timeline-dag-put-branch cur-dag new-branch new-brec next-act)))
                  (set! status 'ok)
                  (set! out-len (length (timeline-dag-branches new-dag)))
                  new-dag))))))
      (case status
        ((ok)
         (%timeline-record-key! store session-id)
         (%bump-box! (.@ store head-rev-box))
         (%bump-box! (.@ store commits-box))
         out-len)
        ((conflict)
         (%bump-box! (.@ store toctou-conflicts-box))
         #f)
        (else #f))))))

(def (timeline-step! store plane session-id slot model-id prompt max-toks)
  (if (timeline-store-closed? store)
    #f
    (let* ((tbl (.@ store timelines-tbl))
           (dag (if (timeline-store-closed? store)
                  #f
                  (or (concurrent-table-ref tbl session-id #f) (timeline-empty-dag)))))
      (if (not dag)
        #f
        (let* ((bname (timeline-dag-active-branch dag))
               (brec  (or (timeline-dag-get-branch dag bname)
                          (timeline-make-branch-rec "" 0 '())))
               (sig   (timeline-branch-head-signature brec))
               (hist  (cdr (assq 'entries brec)))
               (prev-cursor (and (pair? hist) (cdr (assq 'cursor-tok (car hist)))))
               (next-turn   (+ (length hist) 1))
               (res (with-idwr-control-plane plane
                      (lambda ()
                        (idwr-eff-decode! plane prompt slot max-toks 0 0 prev-cursor))))
               (cur (cdr (assq 'last-token-id res)))
               (nt  (cdr (assq 'total-tokens res)))
               (ple (cdr (assq 'total-ple-lookups res)))
               (seed (prompt->seed-token prompt))
               (entry (timeline-make-cut-entry next-turn slot model-id cur nt ple seed)))
          (if (not (timeline-store-commit-step-entry! store session-id bname sig entry))
            #f
            `((session-id     . ,session-id)
              (branch         . ,bname)
              (turn-idx       . ,next-turn)
              (model-id       . ,model-id)
              (cursor-tok     . ,cur)
              (tokens         . ,nt)
              (ple-lookups    . ,ple)
              (seal           . ,(cdr (assq 'seal entry)))
              (max-active-big . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))

(def (timeline-rewind! store plane session-id target-turn new-slot new-model prompt max-toks)
  (if (timeline-store-closed? store)
    #f
    (let* ((tbl (.@ store timelines-tbl))
           (dag (and (not (timeline-store-closed? store)) (concurrent-table-ref tbl session-id #f))))
      (if (not dag)
        #f
        (let* ((bname (timeline-dag-active-branch dag))
               (brec  (timeline-dag-get-branch dag bname))
               (sig   (timeline-branch-head-signature brec))
               (hist  (if brec (cdr (assq 'entries brec)) '()))
               (cur-len (length hist)))
          (if (or (< target-turn 1) (> target-turn cur-len))
            #f
            (let* ((kept (timeline-slice-entries-to-turn hist target-turn))
                   (target-entry (and (pair? kept) (car kept))))
              (if (or (not target-entry) (not (timeline-verify-cut-seal target-entry)))
                (begin (%bump-box! (.@ store seal-rejects-box)) #f)
                (let* ((restored-cursor (cdr (assq 'cursor-tok target-entry)))
                       (old-model       (cdr (assq 'model-id target-entry)))
                       (res (with-idwr-control-plane plane
                              (lambda ()
                                (idwr-eff-decode! plane prompt new-slot max-toks 0 0 restored-cursor))))
                       (bcur  (cdr (assq 'last-token-id res)))
                       (bnt   (cdr (assq 'total-tokens res)))
                       (bple  (cdr (assq 'total-ple-lookups res)))
                       (bturn (+ target-turn 1))
                       (bseed (prompt->seed-token prompt))
                       (bentry (timeline-make-cut-entry bturn new-slot new-model bcur bnt bple bseed))
                       (committed?
                         (let ((status 'closed))
                           (concurrent-table-update! tbl session-id
                             (lambda (existed? old)
                               (if (or (timeline-store-closed? store) (not existed?) (not old))
                                 (begin (set! status 'closed) (if existed? old #f))
                                 (let ((cur-brec (timeline-dag-get-branch old bname)))
                                   (if (or (not cur-brec)
                                           (not (timeline-head-signature-matches? sig cur-brec)))
                                     (begin (set! status 'conflict) old)
                                     (let* ((new-brec (timeline-make-branch-rec
                                                        (cdr (assq 'parent cur-brec))
                                                        (cdr (assq 'fork-turn cur-brec))
                                                        (cons bentry kept)))
                                            (new-dag  (timeline-dag-put-branch old bname new-brec bname)))
                                       (set! status 'ok)
                                       new-dag))))))
                           (case status
                             ((ok)
                              (%bump-box! (.@ store head-rev-box))
                              (%bump-box! (.@ store commits-box))
                              #t)
                             ((conflict)
                              (%bump-box! (.@ store toctou-conflicts-box))
                              #f)
                             (else #f)))))
                  (if (not committed?)
                    #f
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
                      (max-active-big    . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))))))

(def (timeline-branch! store plane session-id source-branch target-turn
                       new-branch new-slot new-model prompt max-toks)
  (if (timeline-store-closed? store)
    #f
    (let* ((tbl (.@ store timelines-tbl))
           (dag (and (not (timeline-store-closed? store)) (concurrent-table-ref tbl session-id #f))))
      (if (or (not dag)
              (not (string? new-branch))
              (= (string-length new-branch) 0)
              (timeline-dag-get-branch dag new-branch))
        #f
        (let* ((src-name (if (and (string? source-branch) (> (string-length source-branch) 0))
                           source-branch
                           (timeline-dag-active-branch dag)))
               (src-rec  (timeline-dag-get-branch dag src-name))
               (src-hist (if src-rec (cdr (assq 'entries src-rec)) '()))
               (src-len  (length src-hist)))
          (if (or (not src-rec) (< target-turn 1) (> target-turn src-len))
            #f
            (let* ((kept (timeline-slice-entries-to-turn src-hist target-turn))
                   (target-entry (and (pair? kept) (car kept))))
              (if (or (not target-entry) (not (timeline-verify-cut-seal target-entry)))
                (begin (%bump-box! (.@ store seal-rejects-box)) #f)
                (let* ((restored-cursor (cdr (assq 'cursor-tok target-entry)))
                       (res (with-idwr-control-plane plane
                              (lambda ()
                                (idwr-eff-decode! plane prompt new-slot max-toks 0 0 restored-cursor))))
                       (bcur  (cdr (assq 'last-token-id res)))
                       (bnt   (cdr (assq 'total-tokens res)))
                       (bple  (cdr (assq 'total-ple-lookups res)))
                       (bturn (+ target-turn 1))
                       (bseed (prompt->seed-token prompt))
                       (bentry (timeline-make-cut-entry bturn new-slot new-model bcur bnt bple bseed))
                       (new-brec (timeline-make-branch-rec src-name target-turn (cons bentry kept)))
                       (bcnt (timeline-store-commit-branch-rec! store session-id new-branch new-brec #t)))
                  (if (not bcnt)
                    #f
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
                      (max-active-big         . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))))))

(def (timeline-checkout! store session-id branch-name)
  (if (timeline-store-closed? store)
    #f
    (let ((tbl (.@ store timelines-tbl))
          (status 'none)
          (result #f))
      (concurrent-table-update! tbl session-id
        (lambda (existed? dag)
          (if (or (timeline-store-closed? store) (not existed?) (not dag))
            (begin (set! status 'none) (if existed? dag #f))
            (let ((brec (timeline-dag-get-branch dag branch-name)))
              (if (not brec)
                (begin (set! status 'none) dag)
                (let* ((entries (cdr (assq 'entries brec)))
                       (head    (and (pair? entries) (car entries))))
                  (if (or (not head) (not (timeline-verify-cut-seal head)))
                    (begin (set! status 'seal-reject) dag)
                    (begin
                      (set! status 'ok)
                      (set! result
                        `((session-id    . ,session-id)
                          (active-branch . ,branch-name)
                          (turns         . ,(length entries))
                          (head-cursor   . ,(cdr (assq 'cursor-tok head)))
                          (head-model    . ,(cdr (assq 'model-id head)))
                          (head-seal     . ,(cdr (assq 'seal head)))
                          (seal-verified . #t)))
                      `((active-branch . ,branch-name)
                        (branches      . ,(timeline-dag-branches dag)))))))))))
      (case status
        ((ok) result)
        ((seal-reject) (%bump-box! (.@ store seal-rejects-box)) #f)
        (else #f)))))

(def (timeline-tree store session-id)
  (let* ((tbl (.@ store timelines-tbl))
         (dag (concurrent-table-ref tbl session-id #f)))
    (if (not dag)
      #f
      (let* ((act (timeline-dag-active-branch dag))
             (bs  (timeline-dag-branches dag))
             (rows
               (map (lambda (kv)
                      (let* ((nm   (car kv))
                             (rec  (cdr kv))
                             (ents (cdr (assq 'entries rec)))
                             (head (and (pair? ents) (car ents)))
                             (mp   (and head (assq 'merge-parent-branch head))))
                        `((name              . ,nm)
                          (parent            . ,(cdr (assq 'parent rec)))
                          (fork-turn         . ,(cdr (assq 'fork-turn rec)))
                          (merge-parent      . ,(if mp (cdr mp) ""))
                          (active            . ,(equal? nm act))
                          (turns             . ,(length ents))
                          (latest-model      . ,(if head (cdr (assq 'model-id head)) ""))
                          (latest-cursor     . ,(if head (cdr (assq 'cursor-tok head)) 0))
                          (latest-seal       . ,(if head (cdr (assq 'seal head)) 0))
                          (latest-proof-cert . ,(timeline-entry-proof-cert head)))))
                    bs)))
        `((session-id    . ,session-id)
          (active-branch . ,act)
          (branch-count  . ,(length bs))
          (branches      . ,rows))))))

(def (timeline-compare store session-id branch-a branch-b)
  (let* ((tbl (.@ store timelines-tbl))
         (dag (concurrent-table-ref tbl session-id #f)))
    (if (or (not dag) (equal? branch-a branch-b))
      #f
      (let ((ra (timeline-dag-get-branch dag branch-a))
            (rb (timeline-dag-get-branch dag branch-b)))
        (if (or (not ra) (not rb))
          #f
          (let* ((ea (cdr (assq 'entries ra)))
                 (eb (cdr (assq 'entries rb)))
                 (ha (and (pair? ea) (car ea)))
                 (hb (and (pair? eb) (car eb))))
            (if (or (not ha) (not hb)
                    (not (timeline-verify-cut-seal ha))
                    (not (timeline-verify-cut-seal hb)))
              (begin (%bump-box! (.@ store seal-rejects-box)) #f)
              (let* ((lca    (timeline-compute-lca-turn ea eb))
                     (ta     (timeline-branch-telemetry ea))
                     (tb     (timeline-branch-telemetry eb))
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
                  (recommended-winner  . ,winner))))))))))

(def (timeline-merge! store plane session-id source-branch target-branch
                      new-slot new-model prompt max-toks (proof-cert ""))
  (if (timeline-store-closed? store)
    #f
    (let* ((tbl (.@ store timelines-tbl))
           (dag (and (not (timeline-store-closed? store)) (concurrent-table-ref tbl session-id #f))))
      (if (or (not dag)
              (not (string? source-branch))
              (not (string? target-branch))
              (= (string-length source-branch) 0)
              (= (string-length target-branch) 0)
              (equal? source-branch target-branch))
        #f
        (let ((srec (timeline-dag-get-branch dag source-branch))
              (trec (timeline-dag-get-branch dag target-branch)))
          (if (or (not srec) (not trec))
            #f
            (let* ((ssig  (timeline-branch-head-signature srec))
                   (tsig  (timeline-branch-head-signature trec))
                   (sents (cdr (assq 'entries srec)))
                   (tents (cdr (assq 'entries trec)))
                   (shead (and (pair? sents) (car sents)))
                   (thead (and (pair? tents) (car tents))))
              (if (or (not shead) (not thead)
                      (not (timeline-verify-cut-seal shead))
                      (not (timeline-verify-cut-seal thead)))
                (begin (%bump-box! (.@ store seal-rejects-box)) #f)
                (let* ((lca       (timeline-compute-lca-turn sents tents))
                       (src-cur   (cdr (assq 'cursor-tok shead)))
                       (src-seal  (cdr (assq 'seal shead)))
                       (tgt-seal  (cdr (assq 'seal thead)))
                       (mturn     (+ (length tents) 1))
                       (res (with-idwr-control-plane plane
                              (lambda ()
                                (idwr-eff-decode! plane prompt new-slot max-toks 0 0 src-cur))))
                       (mcur  (cdr (assq 'last-token-id res)))
                       (mnt   (cdr (assq 'total-tokens res)))
                       (mple  (cdr (assq 'total-ple-lookups res)))
                       (mseed (bitwise-xor (prompt->seed-token prompt) (bitwise-and src-seal #xFFFF)))
                       (base  (timeline-make-cut-entry mturn new-slot new-model mcur mnt mple mseed proof-cert))
                       (mentry (append base
                                       `((merge-parent-branch . ,source-branch)
                                         (merge-parent-seal   . ,src-seal)
                                         (merge-parent-cursor . ,src-cur))))
                       (committed?
                         (let ((status 'closed))
                           (concurrent-table-update! tbl session-id
                             (lambda (existed? cur-dag)
                               (if (or (timeline-store-closed? store) (not existed?) (not cur-dag))
                                 (begin (set! status 'closed) (if existed? cur-dag #f))
                                 (let ((cur-srec (timeline-dag-get-branch cur-dag source-branch))
                                       (cur-trec (timeline-dag-get-branch cur-dag target-branch)))
                                   (if (or (not cur-srec) (not cur-trec)
                                           (not (timeline-head-signature-matches? ssig cur-srec))
                                           (not (timeline-head-signature-matches? tsig cur-trec)))
                                     (begin (set! status 'conflict) cur-dag)
                                     (let* ((new-trec (timeline-make-branch-rec
                                                        (cdr (assq 'parent cur-trec))
                                                        (cdr (assq 'fork-turn cur-trec))
                                                        (cons mentry (cdr (assq 'entries cur-trec)))))
                                            (new-dag  (timeline-dag-put-branch cur-dag target-branch new-trec target-branch)))
                                       (set! status 'ok)
                                       new-dag))))))
                           (case status
                             ((ok)
                              (%bump-box! (.@ store head-rev-box))
                              (%bump-box! (.@ store commits-box))
                              #t)
                             ((conflict)
                              (%bump-box! (.@ store toctou-conflicts-box))
                              #f)
                             (else #f)))))
                  (if (not committed?)
                    #f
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
                      (proof-cert          . ,(timeline-entry-proof-cert mentry))
                      (max-active-big      . ,(atomic-box-ref (.@ plane max-active-big-box))))))))))))))

(def (timeline-fork-prefix store session-id source-branch target-turn new-branch-names)
  (let* ((tbl (.@ store timelines-tbl))
         (dag (concurrent-table-ref tbl session-id #f)))
    (if (not dag)
      #f
      (let* ((src-name (if (and (string? source-branch) (> (string-length source-branch) 0))
                         source-branch
                         (timeline-dag-active-branch dag)))
             (src-rec  (timeline-dag-get-branch dag src-name))
             (src-hist (if src-rec (cdr (assq 'entries src-rec)) '()))
             (src-len  (length src-hist))
             (dup?     (ormap (lambda (nm) (timeline-dag-get-branch dag nm)) new-branch-names)))
        (if (or (not src-rec) dup? (< target-turn 1) (> target-turn src-len))
          #f
          (let* ((kept (timeline-slice-entries-to-turn src-hist target-turn))
                 (base-entry (and (pair? kept) (car kept))))
            (if (or (not base-entry) (not (timeline-verify-cut-seal base-entry)))
              (begin (%bump-box! (.@ store seal-rejects-box)) #f)
              `((src-name    . ,src-name)
                (kept        . ,kept)
                (base-cursor . ,(cdr (assq 'cursor-tok base-entry)))))))))))

(def (timeline-install-branch-cut! store session-id src-name target-turn branch-name
                                   slot model-id kept cursor-tok ntoks ple seed)
  (let* ((bturn (+ target-turn 1))
         (entry (timeline-make-cut-entry bturn slot model-id cursor-tok ntoks ple seed))
         (brec  (timeline-make-branch-rec src-name target-turn (cons entry kept))))
    (and (timeline-store-commit-branch-rec! store session-id branch-name brec #f)
         entry)))

(def (timeline-session-count store)
  (let* ((tbl (.@ store timelines-tbl))
         (ks  (:- (atomic-box-ref (.@ store keys-box) (memory-order acquire)) :list)))
    (let lp ((xs ks) (cnt 0))
      (if (null? xs)
        cnt
        (lp (cdr xs)
            (if (concurrent-table-ref tbl (car xs) #f) (fx+ cnt 1) cnt))))))

(def (timeline-list-summary store)
  (let* ((tbl (.@ store timelines-tbl))
         (ks  (:- (atomic-box-ref (.@ store keys-box) (memory-order acquire)) :list)))
    (let lp ((xs ks) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((k   (car xs))
               (dag (concurrent-table-ref tbl k #f)))
          (if dag
            (let* ((act  (timeline-dag-active-branch dag))
                   (brec (timeline-dag-get-branch dag act))
                   (h    (if brec (cdr (assq 'entries brec)) '())))
              (lp (cdr xs)
                  (cons (list k (length h)
                              (if (pair? h) (cdr (assq 'cursor-tok (car h))) 0))
                        acc)))
            (lp (cdr xs) acc)))))))

(def (timeline-dag-snapshot store session-id)
  (concurrent-table-ref (.@ store timelines-tbl) session-id #f))

(def (timeline-set-branch-entries! store session-id bname new-entries)
  (if (timeline-store-closed? store)
    #f
    (let ((tbl (.@ store timelines-tbl))
          (status 'closed))
      (concurrent-table-update! tbl session-id
        (lambda (existed? dag)
          (if (timeline-store-closed? store)
            (begin (set! status 'closed) (if existed? dag #f))
            (let* ((brec (and existed? dag (timeline-dag-get-branch dag bname)))
                   (ok?  (and brec (timeline-entries-contiguous? new-entries))))
              (if (not ok?)
                (begin (set! status 'seal-reject) (if existed? dag #f))
                (let* ((new-rec (timeline-make-branch-rec (cdr (assq 'parent brec))
                                                          (cdr (assq 'fork-turn brec))
                                                          new-entries))
                       (new-dag (timeline-dag-put-branch dag bname new-rec (timeline-dag-active-branch dag))))
                  (set! status 'ok)
                  new-dag))))))
      (case status
        ((ok)
         (%bump-box! (.@ store head-rev-box))
         (%bump-box! (.@ store commits-box))
         #t)
        ((seal-reject)
         (%bump-box! (.@ store seal-rejects-box))
         #f)
        (else #f)))))
