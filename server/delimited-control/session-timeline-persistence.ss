;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/delimited-control/session-timeline-persistence
;;; Feature: Wait-free `:std/sync/atomic` temp-file nonce sequencing, atomic
;;;            `.tmp -> rename-file` record persistence with fail-safe cleanup,
;;;            whole-DAG FNV-1a envelope sealing, and fail-closed v1/v2 disk
;;;            save/load on lock-free `ConcurrentTable` and exact-once
;;;            closed-store fencing.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO mutexes.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/server/delimited-control/session-timeline-dag
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export
  timeline-next-atomic-tmp-nonce!
  timeline-atomic-tmp-nonce
  timeline-write-atomic-record!
  timeline-save-disk!
  timeline-load-disk!)

;; Wait-free global atomic temp-file sequence generator (replaces raw mutex).
(def %timeline-tmp-nonce-box (make-atomic-fxbox 0))

(def (timeline-next-atomic-tmp-nonce!)
  (fx+ 1 (atomic-fxbox-fetch-add! %timeline-tmp-nonce-box 1 'relaxed)))

(def (timeline-atomic-tmp-nonce)
  (atomic-fxbox-ref %timeline-tmp-nonce-box 'acquire))

(def (%store-closed? store)
  (let ((cb (and (object? store) (.has? store closed-box) (.@ store closed-box))))
    (and cb (fx= (atomic-fxbox-ref cb 'acquire) 1))))

(def (%store-bump-atomic! store slot-name)
  (when (object? store)
    (let ((b (case slot-name
               ((commits)      (and (.has? store commits-box)      (.@ store commits-box)))
               ((head-rev)     (and (.has? store head-rev-box)     (.@ store head-rev-box)))
               ((seal-rejects) (and (.has? store seal-rejects-box) (.@ store seal-rejects-box)))
               ((disk-saves)   (and (.has? store disk-saves-box)   (.@ store disk-saves-box)))
               ((disk-loads)   (and (.has? store disk-loads-box)   (.@ store disk-loads-box)))
               (else #f))))
      (when b
        (atomic-fxbox-fetch-add! b 1 'relaxed)))))

(def (timeline-write-atomic-record! path rec)
  (let* ((seq (timeline-next-atomic-tmp-nonce!))
         (tmp (string-append path ".st."
                             (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (ok? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (p) (write rec p) (newline p) (force-output p)))
      (host-storage-rename-file tmp path)
      (set! ok? #t)
      (finally
        (unless ok?
          (with-catch (lambda (_e) #f)
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (%store-record-key! store sid)
  (let ((kb (and (object? store) (.has? store keys-box) (.@ store keys-box))))
    (when kb
      (let cas ()
        (let ((cur (:- (atomic-box-ref kb (memory-order acquire)) :list)))
          (unless (member sid cur)
            (let ((nxt (cons sid cur)))
              (unless (eq? (atomic-box-compare-and-swap! kb cur nxt (memory-order acquire-release)) cur)
                (cas)))))))))

;; Atomically persists the entire multi-branch session DAG wrapped in a
;; whole-DAG FNV-1a envelope seal (PID + wait-free atomic nonce `.tmp` -> rename).
(def (timeline-save-disk! store session-id path)
  (if (or (%store-closed? store)
          (not (string? session-id))
          (not (string? path))
          (= (string-length path) 0))
    #f
    (let* ((tbl (.@ store timelines-tbl))
           (dag (and (not (%store-closed? store))
                     (concurrent-table-ref tbl session-id #f))))
      (if (not dag)
        #f
        (let* ((act  (timeline-dag-active-branch dag))
               (bs   (timeline-dag-branches dag))
               (abrc (and act (timeline-dag-get-branch dag act)))
               (aent (if abrc (cdr (assq 'entries abrc)) '())))
          (if (or (null? bs)
                  (null? aent)
                  (not (timeline-dag-valid? dag)))
            (begin
              (%store-bump-atomic! store 'seal-rejects)
              #f)
            (let* ((payload (list 'kont-idwr-session-dag-v2 session-id act bs))
                   (eseal   (timeline-envelope-seal payload))
                   (rec     (list payload eseal)))
              (timeline-write-atomic-record! path rec)
              (%store-bump-atomic! store 'disk-saves)
              `((session-id        . ,session-id)
                (path              . ,path)
                (active-branch     . ,act)
                (branch-count      . ,(length bs))
                (turns-saved       . ,(length aent))
                (latest-cursor     . ,(cdr (assq 'cursor-tok (car aent))))
                (latest-proof-cert . ,(timeline-entry-proof-cert (car aent)))
                (envelope-seal     . ,eseal)))))))))

;; Fail-closed loader supporting both v1 single-branch and v2 multi-branch DAG:
;; verifies envelope FNV-1a seal, unique branch names, contiguous turn order,
;; and full field-bound cut seal across every branch before atomic install.
(def (timeline-load-disk! store path (override-session-id #f))
  (if (or (%store-closed? store)
          (not (string? path))
          (= (string-length path) 0))
    #f
    (with-catch
      (lambda (_e)
        (%store-bump-atomic! store 'seal-rejects)
        #f)
      (lambda ()
        (let ((rec (host-storage-call-with-input-file path read)))
          (if (and (list? rec)
                   (= (length rec) 2)
                   (list? (car rec))
                   (exact-integer? (cadr rec)))
            (let* ((payload      (car rec))
                   (stored-eseal (cadr rec))
                   (calc-eseal   (timeline-envelope-seal payload))
                   (tag          (and (pair? payload) (car payload))))
              (cond
               ((not (= stored-eseal calc-eseal))
                (%store-bump-atomic! store 'seal-rejects)
                #f)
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
                       (abrc       (timeline-dag-get-branch dag act)))
                  (if (and abrc (timeline-dag-valid? dag))
                    (let ((aent (cdr (assq 'entries abrc)))
                          (tbl  (.@ store timelines-tbl)))
                      (let ((installed? #f))
                        (concurrent-table-update! tbl target-sid
                          (lambda (existed? old)
                            (if (%store-closed? store)
                              (begin (set! installed? #f) (if existed? old #f))
                              (begin (set! installed? #t) dag))))
                        (if (not installed?)
                          #f
                          (begin
                            (%store-record-key! store target-sid)
                            (%store-bump-atomic! store 'head-rev)
                            (%store-bump-atomic! store 'commits)
                            (%store-bump-atomic! store 'disk-loads)
                            `((session-id        . ,target-sid)
                              (active-branch     . ,act)
                              (branch-count      . ,(length bs))
                              (turns-loaded      . ,(length aent))
                              (latest-cursor     . ,(cdr (assq 'cursor-tok (car aent))))
                              (latest-proof-cert . ,(timeline-entry-proof-cert (car aent)))
                              (envelope-seal     . ,stored-eseal)
                              (seal-verified     . #t))))))
                    (begin
                      (%store-bump-atomic! store 'seal-rejects)
                      #f))))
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
                  (if (timeline-entries-contiguous? entries)
                    (let ((dag `((active-branch . "main")
                                 (branches      . (("main" . ,(timeline-make-branch-rec "" 0 entries))))))
                          (tbl (.@ store timelines-tbl)))
                      (let ((installed? #f))
                        (concurrent-table-update! tbl target-sid
                          (lambda (existed? old)
                            (if (%store-closed? store)
                              (begin (set! installed? #f) (if existed? old #f))
                              (begin (set! installed? #t) dag))))
                        (when installed?
                          (%store-record-key! store target-sid))
                        (if (not installed?)
                          #f
                          (begin
                            (%store-bump-atomic! store 'head-rev)
                            (%store-bump-atomic! store 'commits)
                            (%store-bump-atomic! store 'disk-loads)
                            `((session-id        . ,target-sid)
                              (active-branch     . "main")
                              (branch-count      . 1)
                              (turns-loaded      . ,(length entries))
                              (latest-cursor     . ,(cdr (assq 'cursor-tok (car entries))))
                              (latest-proof-cert . ,(timeline-entry-proof-cert (car entries)))
                              (envelope-seal     . ,stored-eseal)
                              (seal-verified     . #t))))))
                    (begin
                      (%store-bump-atomic! store 'seal-rejects)
                      #f))))
               (else
                (%store-bump-atomic! store 'seal-rejects)
                #f)))
            (begin
              (%store-bump-atomic! store 'seal-rejects)
              #f)))))))
