;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 44: Named Multi-Turn Session Timelines & FNV-1a-Sealed Time-Travel
;;; Rewind (`server/delimited-control/session-timeline.ss`, `REQ-IDWR-41`).
;;;   Generalizes single-slot continuation cuts into an isolated multi-session
;;;   store where every turn seals an immutable FNV-1a Continuation Cut and any
;;;   named session can be rewound to turn `k` (with fail-closed FNV-1a seal
;;;   verification and exact cursor restoration) and branched onto another
;;;   specialist model (e.g., `Gemma-4-26B` -> rewind -> `Qwen4-35B` 40L + Cold PLE)
;;;   while strictly enforcing `active_big <= 1` & `0 MB GPU` Coordinator.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/checkpoint)

(export
  idwr-session-rewind-admitted?
  idwr-session-persist-admitted?
  SessionTimelineStore.
  make-session-timeline-store
  timeline-step!
  timeline-rewind!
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

(.def (SessionTimelineStore. self [EpistemicEngine.])
  engine-id:     'session-timeline-store
  role:          'delimited-session-time-travel-store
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

(def (timeline-step! store plane session-id slot model-id prompt max-toks)
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (hist (begin
                 (mutex-lock! mtx)
                 (let ((h (or (hash-get tbl session-id) '())))
                   (mutex-unlock! mtx)
                   h)))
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
    (hash-put! tbl session-id (cons entry (or (hash-get tbl session-id) '())))
    (mutex-unlock! mtx)
    `((session-id     . ,session-id)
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
         (hist (begin
                 (mutex-lock! mtx)
                 (let ((h (or (hash-get tbl session-id) '())))
                   (mutex-unlock! mtx)
                   h)))
         (cur-len (length hist)))
    (if (or (< target-turn 1) (> target-turn cur-len))
      #f
      (let* ((kept (let lp ((xs hist))
                     (if (or (null? xs) (<= (cdr (assq 'turn-idx (car xs))) target-turn))
                       xs
                       (lp (cdr xs)))))
             (target-entry (and (pair? kept) (car kept))))
        (if (or (not target-entry) (not (%verify-cut-seal target-entry)))
          #f
          (let* ((restored-cursor (cdr (assq 'cursor-tok target-entry)))
                 (old-model       (cdr (assq 'model-id target-entry)))
                 (res (with-idwr-control-plane plane
                        (lambda ()
                          (idwr-eff-decode! plane prompt new-slot max-toks 6144 0 restored-cursor))))
                 (bcur (cdr (assq 'last-token-id res)))
                 (bnt  (cdr (assq 'total-tokens res)))
                 (bple (cdr (assq 'total-ple-lookups res)))
                 (bturn (+ target-turn 1))
                 (bseed (prompt->seed-token prompt))
                 (bentry (%make-cut-entry bturn new-slot new-model bcur bnt bple bseed)))
            (mutex-lock! mtx)
            (hash-put! tbl session-id (cons bentry kept))
            (mutex-unlock! mtx)
            `((session-id        . ,session-id)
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
              (max-active-big    . ,(unbox (.@ plane max-active-big-box))))))))))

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
                       (let ((h (hash-get tbl k)))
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

(def (timeline-save-disk! store session-id path)
  ;; Atomically persists a named session's entire FNV-1a-sealed turn timeline
  ;; wrapped in a whole-timeline FNV-1a envelope seal (`.tmp` -> `rename-file`).
  (let* ((mtx (.@ store mtx))
         (tbl (.@ store timelines-tbl))
         (hist (begin
                 (mutex-lock! mtx)
                 (let ((h (or (hash-get tbl session-id) '())))
                   (mutex-unlock! mtx)
                   h))))
    (if (or (null? hist)
            (not (andmap %valid-entry-alist? hist)))
      #f
      (let* ((payload (list 'kont-idwr-session-timeline-v1 session-id hist))
             (eseal   (%timeline-envelope-seal payload))
             (tmp     (string-append path ".tmp"))
             (rec     (list payload eseal)))
        (call-with-output-file (list path: tmp truncate: #t)
          (lambda (p) (write rec p) (newline p)))
        (rename-file tmp path)
        `((session-id    . ,session-id)
          (path          . ,path)
          (turns-saved   . ,(length hist))
          (latest-cursor . ,(cdr (assq 'cursor-tok (car hist))))
          (envelope-seal . ,eseal))))))

(def (timeline-load-disk! store path (override-session-id #f))
  ;; Fail-closed loader: verifies whole-timeline envelope FNV-1a seal AND every
  ;; individual turn's FNV-1a Continuation Cut seal before installing into `store`.
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (let ((rec (call-with-input-file path read)))
        (if (and (list? rec)
                 (= (length rec) 2)
                 (list? (car rec))
                 (= (length (car rec)) 3)
                 (eq? (caar rec) 'kont-idwr-session-timeline-v1)
                 (string? (cadar rec))
                 (pair? (caddar rec))
                 (integer? (cadr rec)))
          (let* ((payload      (car rec))
                 (stored-eseal (cadr rec))
                 (calc-eseal   (%timeline-envelope-seal payload))
                 (orig-sid     (cadr payload))
                 (entries      (caddr payload))
                 (target-sid   (if (and (string? override-session-id)
                                        (> (string-length override-session-id) 0))
                                 override-session-id
                                 orig-sid)))
            (if (and (= stored-eseal calc-eseal)
                     (andmap %valid-entry-alist? entries))
              (let ((mtx (.@ store mtx))
                    (tbl (.@ store timelines-tbl)))
                (mutex-lock! mtx)
                (hash-put! tbl target-sid entries)
                (mutex-unlock! mtx)
                `((session-id    . ,target-sid)
                  (turns-loaded  . ,(length entries))
                  (latest-cursor . ,(cdr (assq 'cursor-tok (car entries))))
                  (envelope-seal . ,stored-eseal)
                  (seal-verified . #t)))
              #f))
          #f)))))
