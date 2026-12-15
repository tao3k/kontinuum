;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pressure-Adaptive VPT Migration & Hysteresis Policy
;;; (`runtime/residency/pressure-vpt-policy.ss`, REQ-EMMU-32..36).
;;;
;;; Extracted from `composable-residency-mesh.ss` to keep both modules strictly
;;; below 800 lines while restoring asymmetric promotion hysteresis,
;;; bounded per-expert cooldown, and Rule #9 bidirectional waterfill recovery.

(import (only-in :clan/poo/object .o .@ .call)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export compute-pressure-adaptive-stratum-bps
        mesh-classify-expert-under-pressure
        vpt-migration-admitted-with-hysteresis
        build-pressure-adaptive-vpt-migration-stage)

(def +stratum-zero-copy+ 0)

;; , `ContextualMarkovFederatedBounds.lean` Theorem 17 / #100):
;;   - Under normal pressure (`0`) & healthy headroom (`>= 50%`), returns exact `base-bps`.
;;   - Under WARN pressure (`1`) or tight headroom (`< 50%`), monotonically tightens threshold
;;     so borderline warm experts gracefully migrate on-chip to compact strata (e.g. Q2 1.80x)
;;     BEFORE triggering NVMe evictions.
;;   - Under CRIT pressure (`>= 2`), tightens to `10000` while NEVER downgrading pinned hot experts!
(def (compute-pressure-adaptive-stratum-bps base-bps host-pressure headroom-ratio-x100)
  (let* ((base (max 0 (min 10000 base-bps)))
         (hr   (max 0 (min 100 headroom-ratio-x100))))
    (if (>= host-pressure 2)
      10000
      (let* ((headroom-pen (if (< hr 50) (* (- 50 hr) 60) 0))
             (warn-pen     (if (= host-pressure 1) 2000 0))
             (raw          (+ base headroom-pen warn-pen)))
        (if (< raw 10000) raw 10000)))))

;; Open N-stratum pressure-aware classification (ZERO closed tier cardinality):
;;   - Pinned hot experts (`is-pinned-hot? = #t`) ALWAYS remain in `+stratum-zero-copy+`.
;;   - Every stratum with `min-hit-ratio-bps > 0` tightens via `compute-pressure-adaptive-stratum-bps`;
;;     fallback compact strata (`min-hit-ratio-bps == 0`, e.g. `CompactLowbitStratum.`) catch demotions.
(def (mesh-classify-expert-under-pressure mesh hit-ratio-bps is-pinned-hot?
                                          host-pressure headroom-ratio-x100)
  (let ((ss (.@ mesh strata)))
    (when (null? ss)
      (error "mesh-classify-expert-under-pressure: mesh requires at least 1 stratum"))
    (if is-pinned-hot?
      +stratum-zero-copy+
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



;; Internal open-strata precedence index helper (`0` = highest-precision/hottest
;; stratum in `mesh-obj.strata`, larger = more compact). Zero hardcoded stratum count.
(def (%mesh-stratum-rank ss sid)
  (let lp ((xs ss) (idx 0))
    (cond
     ((null? xs) idx)
     ((= (.@ (car xs) stratum-id) sid) idx)
     (else (lp (cdr xs) (+ idx 1))))))

;; Pure Plane-2 Asymmetric Hysteresis & Cooldown VPT Migration Policy (,
;; `AdaptiveStrataVptAndWeightedWaterfill.lean` Theorems 4–6 / #106–#108):
;;   - Returns `(values admit? dst-sid reason)` where `reason` is one of:
;;     `'noop`, `'pinned-restore`, `'demote`, `'promote`, `'cooldown-block`,
;;     `'hysteresis-block`.
;;   - Emergency demotion under host pressure (`host-pressure >= 1`) fires with
;;     ZERO hysteresis delay and bypasses cooldown so memory reclaim never stalls.
;;   - Pinned hot experts (`pinned? = #t`) ALWAYS target Native Q4 (`0`) and are
;;     NEVER demoted.
;;   - Promotions to strictly hotter strata (`rank < cur-rank`) require BOTH
;;     `elapsed-runs >= cooldown-runs` AND `hit-bps >= min(10000, req + promo-hyst-bps)`.
(def (vpt-migration-admitted-with-hysteresis mesh-obj hit-bps pinned? cur-sid
                                             eff-primary base-bps host-pressure
                                             promo-hyst-bps elapsed-runs cooldown-runs)
  (let* ((ss       (.@ mesh-obj strata))
         (cl-base  (max 0 (min 10000 base-bps)))
         (cl-eff   (max 0 (min 10000 eff-primary)))
         (hyst     (max 0 promo-hyst-bps))
         (cd       (max 0 cooldown-runs))
         (shift    (max 0 (- cl-eff cl-base)))
         (cur-rank (%mesh-stratum-rank ss cur-sid))
         (eval-strata
           (lambda (extra-hyst-for-hotter?)
             (if pinned?
               +stratum-zero-copy+
               (let lp ((xs ss) (idx 0))
                 (if (null? xs)
                   (.@ (car ss) stratum-id)
                   (let* ((s    (car xs))
                          (mbps (.@ s min-hit-ratio-bps))
                          (base-req (cond
                                     ((<= mbps 0) 0)
                                     ((>= host-pressure 2) 10000)
                                     (else (min 10000 (+ mbps shift)))))
                          (req  (if (and extra-hyst-for-hotter?
                                         (< idx cur-rank)
                                         (> mbps 0))
                                  (min 10000 (+ base-req hyst))
                                  base-req)))
                     (if (and (>= hit-bps req)
                              (.call s .admits? hit-bps pinned?))
                       (.@ s stratum-id)
                       (lp (cdr xs) (+ idx 1)))))))))
         (raw-dst  (eval-strata #f))
         (raw-rank (%mesh-stratum-rank ss raw-dst)))
    (cond
     ((= raw-dst cur-sid)
      (values #f cur-sid 'noop))
     (pinned?
      (values #t +stratum-zero-copy+ 'pinned-restore))
     ((> raw-rank cur-rank)
      ;; Demotion to a more compact stratum: zero hysteresis; emergency pressure bypasses cooldown.
      (if (or (>= host-pressure 1) (>= elapsed-runs cd))
        (values #t raw-dst 'demote)
        (values #f cur-sid 'cooldown-block)))
     (else
      ;; Promotion to a hotter/higher-precision stratum: enforce cooldown + asymmetric hysteresis.
      (if (< elapsed-runs cd)
        (values #f cur-sid 'cooldown-block)
        (let* ((hyst-dst  (eval-strata #t))
               (hyst-rank (%mesh-stratum-rank ss hyst-dst)))
          (if (< hyst-rank cur-rank)
            (values #t hyst-dst 'promote)
            (values #f cur-sid 'hysteresis-block))))))))

;; Plane-2 Pressure-Adaptive GPU VPT Migration Cadence Stage (Phases 55–56,
;; `AdaptiveStrataVptAndWeightedWaterfill.lean` Theorems 2 & 4–6 / #104, #106–#108):
;;   - Conforms directly to `CadenceOrchestratorProto.` (`name:`, `trigger-every:`,
;;     `.should-fire?`, `.on-fire!`, `.snapshot`, `.shutdown!`) AND exposes
;;     `.update-pressure!` for live coupling with `make-emmu-expert-vm-budget-actuator`.
;;   - Pure Plane-2 IoC (`ActuatorPortProto.`, ZERO direct `csrc/ffi-*` imports):
;;     enforces asymmetric promotion hysteresis (`promo-hyst-bps`) + bounded `O(1)`
;;     per-`(layer, expert)` cooldown (`migrate-cooldown-runs`, `max-cooldown-entries`)
;;     while keeping emergency WARN/CRIT demotions zero-latency and pinned experts safe.
(def (build-pressure-adaptive-vpt-migration-stage make-cmd-fn validate-cmd-fn mesh-obj port-obj candidates-fn
                                                 vpt-ref: (vpt-handle #f)
                                                 epoch-fn: (epoch-fn #f)
                                                 base-stratum-bps: (base-bps 2000)
                                                 promo-hyst-bps: (promo-hyst 500)
                                                 migrate-cooldown-runs: (migrate-cd 2)
                                                 max-cooldown-entries: (max-cd-cap 4096)
                                                 trigger-every: (every-n 1)
                                                 stage-name: (st-name 'pressure-vpt-migration))
  (let ((thresh-b    (make-atomic-box (max 0 (min 10000 base-bps))))
        (pressure-b  (make-atomic-box 0))
        (migs-b      (make-atomic-box 0))
        (demotes-b   (make-atomic-box 0))
        (promotes-b  (make-atomic-box 0))
        (pinprot-b   (make-atomic-box 0))
        (hyst-blk-b  (make-atomic-box 0))
        (cd-blk-b    (make-atomic-box 0))
        (bank-b      (make-atomic-box 0))
        (runs-b      (make-atomic-box 0))
        (last-mig-ht (make-hash-table))
        (eff-cd-cap  (max 16 max-cd-cap))
        (eff-cd      (max 0 migrate-cd))
        (eff-hyst    (max 0 promo-hyst)))
    (let ((record-mig!
            (lambda (key run-seq)
              (when (and (not (hash-key? last-mig-ht key))
                         (>= (hash-length last-mig-ht) eff-cd-cap))
                ;; Bounded O(1) memory closure: sweep expired cooldown entries first,
                ;; then evict oldest entry if still at cap.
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
              (atomic-box-set! thresh-b (max 0 (min 10000 abps)))
              (atomic-box-set! pressure-b host-pressure)
              (void))
          .on-fire!:
            (lambda (_ctx)
              (let ((run-seq (+ (atomic-box-ref runs-b) 1)))
                (atomic-box-set! runs-b run-seq)
                (let ((cands    (if (procedure? candidates-fn) (candidates-fn) '()))
                      (gpu-ep   (if (procedure? epoch-fn) (epoch-fn) 1))
                      (stage-fn (.@ port-obj vpt-stage-pte-fn))
                      (pub-fn   (.@ port-obj vpt-publish-bank-fn))
                      (eff-th   (atomic-box-ref thresh-b))
                      (pr       (atomic-box-ref pressure-b))
                      (staged   0)
                      (last-dst +stratum-zero-copy+))
                  (for-each
                    (lambda (c)
                      ;; Candidate tuple: `(list layer expert hit-bps pinned? pte-desc cur-sid [on-apply!])`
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
                          (atomic-box-update! pinprot-b (lambda (cur) (+ cur 1))))
                        (let-values (((admit? dst-sid reason)
                                      (vpt-migration-admitted-with-hysteresis
                                        mesh-obj hit-bps pinned? cur-sid
                                        eff-th base-bps pr eff-hyst elapsed eff-cd)))
                          (cond
                           ((eq? reason 'hysteresis-block)
                            (atomic-box-update! hyst-blk-b (lambda (cur) (+ cur 1))))
                           ((eq? reason 'cooldown-block)
                            (atomic-box-update! cd-blk-b (lambda (cur) (+ cur 1))))
                           (admit?
                            (let ((cmd (make-cmd-fn mesh-obj dst-sid 2)))
                              (validate-cmd-fn cmd)
                              (let ((ok (if (procedure? stage-fn)
                                          (= (stage-fn vpt-handle cmd layer expert pte gpu-ep) 0)
                                          #t)))
                                (when ok
                                  (record-mig! key run-seq)
                                  (set! staged (+ staged 1))
                                  (set! last-dst dst-sid)
                                  (atomic-box-update! migs-b (lambda (cur) (+ cur 1)))
                                  (if (eq? reason 'demote)
                                    (atomic-box-update! demotes-b (lambda (cur) (+ cur 1)))
                                    (atomic-box-update! promotes-b (lambda (cur) (+ cur 1))))
                                  (when (procedure? cb!) (cb! dst-sid))))))))))
                    cands)
                  (when (and (> staged 0) (procedure? pub-fn))
                    (let* ((cmd (make-cmd-fn mesh-obj last-dst 2))
                           (bk  (pub-fn vpt-handle cmd gpu-ep)))
                      (when (integer? bk) (atomic-box-set! bank-b bk))))
                  staged)))
          .snapshot:
            (lambda ()
              (hash ("stage"                      (symbol->string st-name))
                    ("runs_total"                 (atomic-box-ref runs-b))
                    ("last_threshold_bps"         (atomic-box-ref thresh-b))
                    ("last_pressure"              (atomic-box-ref pressure-b))
                    ("promo_hyst_bps"             eff-hyst)
                    ("migrate_cooldown_runs"      eff-cd)
                    ("tracked_cooldown_entries"   (hash-length last-mig-ht))
                    ("migrations_total"           (atomic-box-ref migs-b))
                    ("demotions_to_compact_total" (atomic-box-ref demotes-b))
                    ("promotions_to_hot_total"    (atomic-box-ref promotes-b))
                    ("pinned_protected_total"     (atomic-box-ref pinprot-b))
                    ("hysteresis_blocks_total"    (atomic-box-ref hyst-blk-b))
                    ("cooldown_blocks_total"      (atomic-box-ref cd-blk-b))
                    ("active_bank"                (atomic-box-ref bank-b))))
          .shutdown!:
            (lambda () (void))))))
