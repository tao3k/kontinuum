;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/sync/atomic :std/sync/channel)
(include "../dev/proofs/ascent/policy-panel.ss")

(def (ordered-report? reference size result)
  (and (= size (length result))
       (let loop ((xs result) (i 0))
         (or (null? xs)
             (and (= (car xs) (vector-ref reference i))
                  (loop (cdr xs) (+ i 1)))))))

;; A positive descriptor is unique for the lifetime of this worker. Replacing or
;; canceling a grant races the same atomic cell as publication. Zero is consumed.
(def (claim-report! grant expected received expected-count result)
  (and (> expected 0) (= expected received)
       (= expected-count (length result))
       (= expected (atomic-fxbox-compare-and-swap! grant expected 0))))

(let (grant (make-atomic-fxbox 12))
  (unless (and (not (claim-report! grant 12 11 1 '(5)))
               (not (claim-report! grant 12 12 2 '(5)))
               (= 12 (atomic-fxbox-compare-and-swap! grant 12 13))
               (not (claim-report! grant 12 12 1 '(5)))
               (claim-report! grant 13 13 1 '(5))
               (not (claim-report! grant 13 13 1 '(5)))
               (not (claim-report! grant 0 0 1 '(5))))
    (error "report publication guard failed")))

(def (submit-report io id mode size)
  (display id io) (display " " io) (display mode io)
  (display " " io) (display size io) (newline io) (force-output io))

;; A late receipt carries the obsolete descriptor after cancellation. Then a
;; live request produces the single byte per target used by the local reader.
(def (check-observations io next-id)
  (let* ((size 1024) (live (+ next-id 1)) (grant (make-atomic-fxbox next-id)))
    (submit-report io next-id 1 size)
    (unless (= next-id (atomic-fxbox-compare-and-swap! grant next-id live))
      (error "could not replace report"))
    (match (read io)
      ([received _ result]
       (when (claim-report! grant next-id received size result)
         (error "published canceled report"))))
    (submit-report io live 1 size)
    (match (read io)
      ([received _ result]
       (unless (and (claim-report! grant live received size result)
                    (not (claim-report! grant live received size result)))
         (error "duplicate or missing report claim"))
       (let (packed (list->u8vector (map (lambda (bias) (+ bias 99)) result)))
         (submit-report io (+ live 1) 2 size)
         (match (read io)
           ([oracle-id bits]
            (unless (and (= oracle-id (+ live 1)) (= (* size 200) (string-length bits)))
              (error "incomplete threshold oracle"))
            (for (id (in-range size))
              (for (index (in-range 200))
                (unless (eq? (<= (u8vector-ref packed id) index)
                             (char=? #\1 (string-ref bits (+ (* id 200) index))))
                  (error "encoded observation mismatch" id index))))
            (displayln "checked-observations=" (string-length bits)
                       " threshold-bytes=" (u8vector-length packed)))))))))

(def (measure-delivery worker model)
  (let* ((io (open-process (list path: worker arguments: (list model "report-worker")
                                  stdin-redirection: #t stdout-redirection: #t stderr-redirection: #f)))
         (ready (read io))
         (plans (relational-open-program-session (report-program)))
         (out (make-channel 1))
         (ack (make-channel 1))
         (descriptor 42))
    (unless (and (pair? ready) (eq? (car ready) 'ready) (= (cadr ready) 151936)
                 (= (length (list-ref ready 3)) 1024))
      (error "native report worker failed to initialize" ready))
    (displayln "vocab=" (cadr ready) " captured-row-fallbacks=" (caddr ready))
    (check-rows (relational-program-session-run plans) 'planned '((1 4 10 42)))
    (let* ((reference (list->vector (list-ref ready 3)))
           (receiver
            (spawn
             (lambda ()
               (let loop ()
                 (let (message (channel-get out))
                   (unless (eq? message 'stop)
                     (match message
                       ([id size result]
                        ;; Acknowledgement follows receipt and an ordered comparison
                        ;; of the whole vector at the independent reader.
                        (channel-put ack
                          (and (ordered-report? reference size result) id))))
                     (loop))))))))
      (def (query size arm)
        (let* ((start (##current-time-point))
               (id (begin (set! descriptor (+ descriptor 1)) descriptor))
               (planned? (eq? arm 'planned))
               (grant (and planned? (make-atomic-fxbox id))))
          (when planned?
            ;; This descriptor encodes all integers in [0,size), not an
            ;; arbitrary list. The two bounds validate every target ID.
            (unless (and (fixnum? size) (<= 1 size (cadr ready))) (error "bad target interval"))
            (relational-program-replace-source! plans 'qualified (list (list id)))
            (relational-program-replace-source! plans 'report (list (list 1 4 10 7 2 id)))
            (check-rows (relational-program-session-run plans) 'planned (list (list 1 4 10 id))))
          (submit-report io id (if (eq? arm 'group16) 0 1) size)
          (match (read io)
            ([received native-ms result]
             (unless (and (= id received)
                          (or (not planned?) (claim-report! grant id received size result)))
               (error "unqualified report receipt" id received))
             (channel-put out (list id size result))
             (unless (equal? (channel-get ack) id) (error "report delivery mismatch" id))
             (values native-ms (* 1000.0 (- (##current-time-point) start))))
            (bad (error "invalid worker reply" bad)))))
      (try
       (for-each
        (lambda (size)
          (for (trial (in-range -1 9))
            (for (slot (in-range 3))
              (let (arm (vector-ref '#(group16 direct planned) (modulo (+ trial slot) 3)))
                (let-values (((native total) (query size arm)))
                  (when (>= trial 0)
                    (displayln "delivery," size "," trial "," arm "," native "," total)))))))
        '(1 16 64 256 1024))
       (check-observations io (+ descriptor 1))
       (finally
        (channel-put out 'stop)
        (thread-join! receiver)
        (display 0 io) (newline io)
        (force-output io)
        (unless (zero? (process-status io)) (error "native report worker exited with failure"))
        (close-port io))))))

(let (args (member "--delivery" (command-line)))
  (when args (measure-delivery (cadr args) (caddr args))))
