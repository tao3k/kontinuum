;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pressure-Adaptive Stratum Classification & Hysteresis VPT Migration
;;; (`runtime/residency/pressure-adaptive-strata.ss`).
;;;
;;; Extracted from `composable-residency-mesh.ss` so both files stay well below
;;; 800 lines while keeping Plane-2 pure Gerbil-POO (zero `csrc/ffi-*` imports).

(import (only-in :clan/poo/object .o .@ .call)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate))

(export compute-pressure-adaptive-stratum-bps
        %mesh-classify-expert-under-pressure
        %vpt-migration-admitted-with-hysteresis
        %make-pressure-adaptive-vpt-migration-stage)

(def (compute-pressure-adaptive-stratum-bps base-bps host-pressure headroom-ratio-x100)
  (let* ((base (max 0 (min 10000 base-bps)))
         (hr   (max 0 (min 100 headroom-ratio-x100))))
    (if (>= host-pressure 2)
      10000
      (let* ((headroom-pen (if (< hr 50) (* (- 50 hr) 60) 0))
             (warn-pen     (if (= host-pressure 1) 2000 0))
             (raw          (+ base headroom-pen warn-pen)))
        (if (< raw 10000) raw 10000)))))

(def (%mesh-classify-expert-under-pressure mesh hit-ratio-bps is-pinned-hot?
                                           host-pressure headroom-ratio-x100
                                           native-stratum-id)
  (let ((ss (.@ mesh strata)))
    (when (null? ss)
      (error "mesh-classify-expert-under-pressure: mesh requires at least 1 stratum"))
    (if is-pinned-hot?
      native-stratum-id
      (let lp ((xs ss))
        (if (null? xs)
          (.@ (car ss) stratum-id)
          (let* ((s     (car xs))
                 (mbps  (.@ s min-hit-ratio-bps))
                 (eff   (if (> mbps 0)
                          (compute-pressure-adaptive-stratum-bps
                            mbps host-pressure headroom-ratio-x100)
                          0)))
            (if (and (>= hit-ratio-bps eff)
                     (.call s .admits? hit-ratio-bps is-pinned-hot?))
              (.@ s stratum-id)
              (lp (cdr xs)))))))))

(def (%mesh-stratum-rank ss sid)
  (let lp ((xs ss) (idx 0))
    (cond
     ((null? xs) idx)
     ((= (.@ (car xs) stratum-id) sid) idx)
     (else (lp (cdr xs) (+ idx 1))))))

(def (%vpt-migration-admitted-with-hysteresis mesh-obj hit-bps pinned? cur-sid
                                              eff-primary base-bps host-pressure
                                              promo-hyst-bps elapsed-runs cooldown-runs
                                              native-stratum-id)
  (let* ((ss       (.@ mesh-obj strata))
         (cl-hit   (max 0 (min 10000 hit-bps)))
         (cl-pr    (max 0 host-pressure))
         (cl-base  (max 0 (min 10000 base-bps)))
         (cl-eff   (max 0 (min 10000 eff-primary)))
         (hyst     (max 0 promo-hyst-bps))
         (cd       (max 0 cooldown-runs))
         (shift    (max 0 (- cl-eff cl-base)))
         (cur-rank (%mesh-stratum-rank ss cur-sid))
         (eval-strata
           (lambda (extra-hyst-for-hotter?)
             (if pinned?
               native-stratum-id
               (let lp ((xs ss) (idx 0))
                 (if (null? xs)
                   (.@ (car ss) stratum-id)
                   (let* ((s    (car xs))
                          (mbps (.@ s min-hit-ratio-bps))
                          (base-req (cond
                                     ((<= mbps 0) 0)
                                     ((>= cl-pr 2) 10001)
                                     (else (min 10000 (+ mbps shift)))))
                          (req  (if (and extra-hyst-for-hotter?
                                         (< idx cur-rank)
                                         (> mbps 0))
                                  (if (>= cl-pr 2) 10001 (min 10000 (+ base-req hyst)))
                                  base-req)))
                     (if (and (>= cl-hit req)
                              (.call s .admits? cl-hit pinned?))
                       (.@ s stratum-id)
                       (lp (cdr xs) (+ idx 1)))))))))
         (raw-dst  (eval-strata #f))
         (raw-rank (%mesh-stratum-rank ss raw-dst)))
    (cond
     ((= raw-dst cur-sid)
      (values #f cur-sid 'noop))
     (pinned?
      (values #t native-stratum-id 'pinned-restore))
     ((> raw-rank cur-rank)
      (if (or (>= cl-pr 1) (>= elapsed-runs cd))
        (values #t raw-dst 'demote)
        (values #f cur-sid 'cooldown-block)))
     ((>= cl-pr 2)
      ;; RT-84: NEVER admit unpinned upward promotion under critical host pressure!
      (values #f cur-sid 'critical-pressure-promote-block))
     (else
      (if (< elapsed-runs cd)
        (values #f cur-sid 'cooldown-block)
        (let* ((hyst-dst  (eval-strata #t))
               (hyst-rank (%mesh-stratum-rank ss hyst-dst)))
          (if (< hyst-rank cur-rank)
            (values #t hyst-dst 'promote)
            (values #f cur-sid 'hysteresis-block))))))))

(def (%make-pressure-adaptive-vpt-migration-stage
       mesh-obj port-obj candidates-fn
       native-stratum-id make-cmd-fn validate-cmd!
       vpt-handle epoch-fn base-bps promo-hyst migrate-cd
       max-cd-cap every-n st-name)
  (let ((stage-mu    (make-completion-fifo-gate 'pressure-adaptive-vpt-stage))
        (thresh-b    (box (max 0 (min 10000 base-bps))))
        (pressure-b  (box 0))
        (migs-b      (box 0))
        (demotes-b   (box 0))
        (promotes-b  (box 0))
        (pinprot-b   (box 0))
        (hyst-blk-b  (box 0))
        (cd-blk-b    (box 0))
        (crit-blk-b  (box 0))
        (bank-b      (box 0))
        (runs-b      (box 0))
        (last-mig-ht (make-hash-table))
        (eff-cd-cap  (max 16 max-cd-cap))
        (eff-cd      (max 0 migrate-cd))
        (eff-hyst    (max 0 promo-hyst)))
    (let ((record-mig!
            (lambda (key run-seq)
              (when (and (not (hash-key? last-mig-ht key))
                         (>= (hash-length last-mig-ht) eff-cd-cap))
                (for-each
                  (lambda (k)
                    (let ((lr (hash-get last-mig-ht k)))
                      (when (and (integer? lr) (>= (- run-seq lr) eff-cd))
                        (hash-remove! last-mig-ht k))))
                  (hash-keys last-mig-ht))
                (when (>= (hash-length last-mig-ht) eff-cd-cap)
                  (let lp ((ks (hash-keys last-mig-ht)) (old-k #f) (old-r #f))
                    (if (null? ks)
                      (when old-k (hash-remove! last-mig-ht old-k))
                      (let* ((k (car ks))
                             (r (or (hash-get last-mig-ht k) 0)))
                        (if (or (not old-r) (< r old-r))
                          (lp (cdr ks) k r)
                          (lp (cdr ks) old-k old-r)))))))
              (hash-put! last-mig-ht key run-seq))))
      (.o name: st-name
          trigger-every: every-n
          should-fire?: #f
          strata-mesh: mesh-obj
          actuator-port: port-obj
          .should-fire?:
            (lambda (_ctx event-seq)
              (and (> every-n 0) (= (modulo event-seq every-n) 0)))
          .update-pressure!:
            (lambda (abps host-pressure)
              (with-completion-fifo-gate stage-mu
                (set-box! thresh-b (max 0 (min 10000 abps)))
                (set-box! pressure-b (max 0 host-pressure)))
              (void))
          .on-fire!:
            (lambda (_ctx)
              (with-completion-fifo-gate stage-mu
                (let ((run-seq (+ (unbox runs-b) 1)))
                  (set-box! runs-b run-seq)
                  (let ((cands    (if (procedure? candidates-fn) (candidates-fn) '()))
                        (gpu-ep   (if (procedure? epoch-fn) (epoch-fn) 1))
                        (stage-fn (.@ port-obj vpt-stage-pte-fn))
                        (pub-fn   (.@ port-obj vpt-publish-bank-fn))
                        (eff-th   (unbox thresh-b))
                        (pr       (unbox pressure-b))
                        (staged   0)
                        (last-dst native-stratum-id))
                    (for-each
                      (lambda (c)
                        (let* ((layer   (list-ref c 0))
                               (expert  (list-ref c 1))
                               (hit-bps (list-ref c 2))
                               (pinned? (and (list-ref c 3) #t))
                               (pte     (list-ref c 4))
                               (cur-sid (list-ref c 5))
                               (cb!     (and (>= (length c) 7) (list-ref c 6)))
                               (key     (cons layer expert))
                               (last-r  (hash-get last-mig-ht key))
                               (elapsed (if (integer? last-r)
                                          (max 0 (- run-seq last-r))
                                          (+ eff-cd 1))))
                          (when (and pinned? (> pr 0))
                            (set-box! pinprot-b (+ (unbox pinprot-b) 1)))
                          (let-values (((admit? dst-sid reason)
                                        (%vpt-migration-admitted-with-hysteresis
                                          mesh-obj hit-bps pinned? cur-sid
                                          eff-th base-bps pr eff-hyst elapsed eff-cd
                                          native-stratum-id)))
                            (cond
                             ((eq? reason 'hysteresis-block)
                              (set-box! hyst-blk-b (+ (unbox hyst-blk-b) 1)))
                             ((eq? reason 'cooldown-block)
                              (set-box! cd-blk-b (+ (unbox cd-blk-b) 1)))
                             ((eq? reason 'critical-pressure-promote-block)
                              (set-box! crit-blk-b (+ (unbox crit-blk-b) 1)))
                             (admit?
                              (let ((cmd (make-cmd-fn mesh-obj dst-sid 2)))
                                (validate-cmd! cmd)
                                (let ((ok (if (procedure? stage-fn)
                                            (= (stage-fn vpt-handle cmd layer expert pte gpu-ep) 0)
                                            #t)))
                                  (when ok
                                    (record-mig! key run-seq)
                                    (set! staged (+ staged 1))
                                    (set! last-dst dst-sid)
                                    (set-box! migs-b (+ (unbox migs-b) 1))
                                    (if (eq? reason 'demote)
                                      (set-box! demotes-b (+ (unbox demotes-b) 1))
                                      (set-box! promotes-b (+ (unbox promotes-b) 1)))
                                    (when (procedure? cb!) (cb! dst-sid))))))))))
                      cands)
                    (when (and (> staged 0) (procedure? pub-fn))
                      (let* ((cmd (make-cmd-fn mesh-obj last-dst 2))
                             (bk  (pub-fn vpt-handle cmd gpu-ep)))
                        (when (integer? bk) (set-box! bank-b bk))))
                    staged))))
          .snapshot:
            (lambda ()
              (with-completion-fifo-gate stage-mu
                (hash ("stage"                      (symbol->string st-name))
                      ("runs_total"                 (unbox runs-b))
                      ("last_threshold_bps"         (unbox thresh-b))
                      ("last_pressure"              (unbox pressure-b))
                      ("promo_hyst_bps"             eff-hyst)
                      ("migrate_cooldown_runs"      eff-cd)
                      ("tracked_cooldown_entries"   (hash-length last-mig-ht))
                      ("migrations_total"           (unbox migs-b))
                      ("demotions_to_compact_total" (unbox demotes-b))
                      ("promotions_to_hot_total"    (unbox promotes-b))
                      ("pinned_protected_total"     (unbox pinprot-b))
                      ("hysteresis_blocks_total"    (unbox hyst-blk-b))
                      ("cooldown_blocks_total"      (unbox cd-blk-b))
                      ("critical_promote_blocks"    (unbox crit-blk-b))
                      ("active_bank"                (unbox bank-b)))))
          .shutdown!:
            (lambda () (void))))))
