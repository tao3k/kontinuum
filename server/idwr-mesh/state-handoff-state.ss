;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StateHandoffState
;;;
;;; Native `:std/sync/atomic` & `:std/sync/mutex-guard` per-lifecycle runtime
;;; state controller for Cross-Node EMMU State Handoff:
;;;   - Lock-free tear-free protocol publication via `atomic-box` with monotonic
;;;     `proto-epoch`;
;;;   - Synchronized `(sleeping . rec)` export lookup under `with-completion-fifo-gate`;
;;;   - Cross-tenant overwrite firewall (rejects import on tenant mismatch);
;;;   - Bounded amortized-O(1) FIFO resident response store eviction;
;;;   - Bounded inventory snapshot with truncation metadata;
;;;   - Wait-free O(1) atomic telemetry synced with legacy lifecycle boxes.
;;; ZERO raw `mutex-lock!`, ZERO custom fan-out wrappers, ZERO C/FFI, ZERO `Any`.

(export +state-handoff-default-max-entries+
        +state-handoff-default-max-inventory+
        gateway-state-handoff-proto
        state-handoff-install-proto!
        state-handoff-node-id
        state-handoff-cluster-fingerprint
        state-handoff-configure-max-entries!
        state-handoff-configure-max-inventory!
        state-handoff-record-firewall-reject!
        state-handoff-record-tamper-reject!
        state-handoff-store-export-lookup
        state-handoff-record-export!
        state-handoff-store-import!
        state-handoff-store-evict!
        state-handoff-store-inventory-snapshot
        state-handoff-telemetry-snapshot)

(import (only-in :clan/poo/object .@)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-serve-default-model-id)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-codec)

(declare (block) (standard-bindings) (extended-bindings))

(def +state-handoff-default-max-entries+ 1024)
(def +state-handoff-default-max-inventory+ 256)
(def +state-handoff-max-tracked-lifecycles+ 64)

(defstruct state-handoff-ctrl
  (proto-atom
   proto-epoch-atom
   proto-reloads-atom
   exports-atom
   imports-atom
   reimports-atom
   evicts-atom
   tamper-rejects-atom
   tenant-conflict-rejects-atom
   firewall-rejects-atom
   evictions-atom
   stored-count-atom
   max-entries-atom
   max-inventory-atom
   fifo-head-box
   fifo-tail-box)
  final: #t)

;; Pure functional amortized-O(1) Okasaki two-list FIFO published via one
;; `atomic-box` (`ZeroRawBoxAndAtomicMopSafety.lean` Thm 5).
(defstruct handoff-lc-fifo-queue (front back) final: #t)

(def %handoff-lc-mu      (make-completion-fifo-gate 'state-handoff-lc-registry))
(def %handoff-lc-tbl     (make-hash-table-eq))
(def %handoff-lc-fifo-ab (make-atomic-box (make-handoff-lc-fifo-queue '() '())))

(def (%handoff-lc-fifo-push! fifo-ab item)
  (let ((q (atomic-box-ref fifo-ab (memory-order acquire))))
    (atomic-box-set! fifo-ab
                     (make-handoff-lc-fifo-queue (handoff-lc-fifo-queue-front q)
                                                 (cons item (handoff-lc-fifo-queue-back q)))
                     (memory-order release))))

(def (%handoff-lc-fifo-pop! fifo-ab)
  (let* ((q (atomic-box-ref fifo-ab (memory-order acquire)))
         (f (handoff-lc-fifo-queue-front q))
         (b (handoff-lc-fifo-queue-back q)))
    (if (pair? f)
      (begin
        (atomic-box-set! fifo-ab (make-handoff-lc-fifo-queue (cdr f) b) (memory-order release))
        (car f))
      (if (null? b)
        #f
        (let ((rev (reverse b)))
          (atomic-box-set! fifo-ab (make-handoff-lc-fifo-queue (cdr rev) '()) (memory-order release))
          (car rev))))))

(def (%fifo-push! head-box tail-box item)
  (let ((cell (cons item '())))
    (if (null? (unbox head-box))
      (begin
        (set-box! head-box cell)
        (set-box! tail-box cell))
      (begin
        (set-cdr! (unbox tail-box) cell)
        (set-box! tail-box cell)))))

(def (%fifo-pop! head-box tail-box)
  (let ((h (unbox head-box)))
    (if (null? h)
      #f
      (let ((item (car h))
            (nxt  (cdr h)))
        (set-box! head-box nxt)
        (when (null? nxt)
          (set-box! tail-box '()))
        item))))

(def (%ctrl-for-lc lc)
  (with-completion-fifo-gate %handoff-lc-mu
    (or (hash-get %handoff-lc-tbl lc)
        (let* ((store (unbox (.@ lc responses-store-box)))
               (ctrl (make-state-handoff-ctrl
                       (make-atomic-box (unbox (.@ lc state-handoff-proto-box)))
                       (make-atomic-fxbox 1)
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox (unbox (.@ lc state-exports-box)))
                       (make-atomic-fxbox (unbox (.@ lc state-imports-box)))
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox (unbox (.@ lc state-tamper-409-box)))
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox 0)
                       (make-atomic-fxbox (hash-length store))
                       (make-atomic-fxbox +state-handoff-default-max-entries+)
                       (make-atomic-fxbox +state-handoff-default-max-inventory+)
                       (box '())
                       (box '()))))
          ;; Seed FIFO queue with any pre-existing resident response keys.
          (hash-for-each
            (lambda (rid _rec)
              (%fifo-push! (state-handoff-ctrl-fifo-head-box ctrl)
                           (state-handoff-ctrl-fifo-tail-box ctrl)
                           rid))
            store)
          (let lp ()
            (when (fx>= (hash-length %handoff-lc-tbl) +state-handoff-max-tracked-lifecycles+)
              (let ((old (%handoff-lc-fifo-pop! %handoff-lc-fifo-ab)))
                (when old
                  (hash-remove! %handoff-lc-tbl old)
                  (lp)))))
          (hash-put! %handoff-lc-tbl lc ctrl)
          (%handoff-lc-fifo-push! %handoff-lc-fifo-ab lc)
          ctrl))))

;; Wait-free fast-path protocol read backed by `atomic-box`, with mutex-guarded
;; lazy default initialization when unset.
(def (gateway-state-handoff-proto gw)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (cur  (atomic-box-ref (state-handoff-ctrl-proto-atom ctrl))))
    (or cur
        (with-completion-fifo-gate (.@ lc mtx)
          (let ((again (or (atomic-box-ref (state-handoff-ctrl-proto-atom ctrl))
                           (unbox (.@ lc state-handoff-proto-box)))))
            (if again
              (begin
                (atomic-box-set! (state-handoff-ctrl-proto-atom ctrl) again)
                again)
              (let ((p (state-handoff-proto-default)))
                (set-box! (.@ lc state-handoff-proto-box) p)
                (atomic-box-set! (state-handoff-ctrl-proto-atom ctrl) p)
                p)))))))

;; Atomically install a validated protocol override and advance `proto-epoch`.
(def (state-handoff-install-proto! gw nxt)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (with-completion-fifo-gate (.@ lc mtx)
      (set-box! (.@ lc state-handoff-proto-box) nxt)
      (atomic-box-set! (state-handoff-ctrl-proto-atom ctrl) nxt)
      (atomic-fxbox-fetch-add! (state-handoff-ctrl-proto-reloads-atom ctrl) 1)
      (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-proto-epoch-atom ctrl) 1) 1))))

(def (state-handoff-node-id gw)
  (let* ((lc  (.@ gw lifecycle))
         (nid (with-completion-fifo-gate (.@ lc mtx)
                (unbox (.@ lc node-id-box)))))
    (if (and (string? nid) (fx> (string-length nid) 0))
      nid
      (string-append "kontinuum-node-" (number->string (.@ gw port))))))

(def (state-handoff-cluster-fingerprint gw dom sid)
  (let* ((ec  (.@ gw emmu-cache))
         (ps  (if ec (emmu-cache-pack-stats-alist ec) '()))
         (gen (state-handoff-alist-ref ps 'generation 0))
         (hex (audit-sha256-hex
                (string-append "emmu:d" (number->string dom)
                               ":g" (number->string gen)
                               ":s" sid))))
    (values gen
            (if (fx>= (string-length hex) 16)
              (substring hex 0 16)
              "0000000000000000"))))

(def (state-handoff-configure-max-entries! gw cap)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (bounded (if (and (fixnum? cap) (fx>= cap 1)) cap 1)))
    (atomic-fxbox-set! (state-handoff-ctrl-max-entries-atom ctrl) bounded)
    bounded))

(def (state-handoff-configure-max-inventory! gw cap)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (bounded (if (and (fixnum? cap) (fx>= cap 1)) cap 1)))
    (atomic-fxbox-set! (state-handoff-ctrl-max-inventory-atom ctrl) bounded)
    bounded))

(def (state-handoff-record-firewall-reject! gw)
  (let ((ctrl (%ctrl-for-lc (.@ gw lifecycle))))
    (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-firewall-rejects-atom ctrl) 1) 1)))

(def (state-handoff-record-tamper-reject! gw)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (nxt  (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-tamper-rejects-atom ctrl) 1) 1)))
    (with-completion-fifo-gate (.@ lc mtx)
      (set-box! (.@ lc state-tamper-409-box) nxt))
    nxt))

;; Synchronized sleep-state + resident-record lookup for state export.
(def (state-handoff-store-export-lookup gw rid)
  (let ((lc (.@ gw lifecycle)))
    (with-completion-fifo-gate (.@ lc mtx)
      (values (and (unbox (.@ lc sleeping-box)) #t)
              (hash-get (unbox (.@ lc responses-store-box)) rid)))))

(def (state-handoff-record-export! gw)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (nxt  (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-exports-atom ctrl) 1) 1)))
    (with-completion-fifo-gate (.@ lc mtx)
      (set-box! (.@ lc state-exports-box) nxt))
    nxt))

;; Atomic cross-tenant overwrite firewall + bounded FIFO resident store import.
;; Returns 'imported, 'reimported, or 'tenant-conflict.
(def (state-handoff-store-import! gw rid dom rec)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (with-completion-fifo-gate (.@ lc mtx)
      (let* ((store    (unbox (.@ lc responses-store-box)))
             (existing (hash-get store rid))
             (cap      (max 1 (atomic-fxbox-ref (state-handoff-ctrl-max-entries-atom ctrl)))))
        (cond
         ((and existing
               (not (= (state-handoff-alist-ref existing 'tenant-domain -1) dom)))
          (atomic-fxbox-fetch-add! (state-handoff-ctrl-tenant-conflict-rejects-atom ctrl) 1)
          'tenant-conflict)
         (existing
          (hash-put! store rid rec)
          (let ((nxt (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-imports-atom ctrl) 1) 1)))
            (set-box! (.@ lc state-imports-box) nxt))
          (atomic-fxbox-fetch-add! (state-handoff-ctrl-reimports-atom ctrl) 1)
          (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store))
          'reimported)
         (else
          ;; Evict oldest resident entries until `hash-length(store) < cap`.
          (let lp ()
            (when (fx>= (hash-length store) cap)
              (let ((old (%fifo-pop! (state-handoff-ctrl-fifo-head-box ctrl)
                                     (state-handoff-ctrl-fifo-tail-box ctrl))))
                (cond
                 ((not old)
                  ;; Fallback if external code inserted keys directly into `store`.
                  (let ((victim #f))
                    (hash-for-each (lambda (k _v) (unless victim (set! victim k))) store)
                    (when victim
                      (hash-remove! store victim)
                      (atomic-fxbox-fetch-add! (state-handoff-ctrl-evictions-atom ctrl) 1)
                      (lp))))
                 ((hash-key? store old)
                  (hash-remove! store old)
                  (atomic-fxbox-fetch-add! (state-handoff-ctrl-evictions-atom ctrl) 1)
                  (lp))
                 (else (lp))))))
          (hash-put! store rid rec)
          (%fifo-push! (state-handoff-ctrl-fifo-head-box ctrl)
                       (state-handoff-ctrl-fifo-tail-box ctrl)
                       rid)
          (let ((nxt (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-imports-atom ctrl) 1) 1)))
            (set-box! (.@ lc state-imports-box) nxt))
          (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store))
          'imported))))))

;; Unwind-safe tenant-verified resident state eviction.
;; Returns 'evicted, 'not-found, or 'tenant-mismatch.
(def (state-handoff-store-evict! gw rid exp-dom)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (with-completion-fifo-gate (.@ lc mtx)
      (let* ((store (unbox (.@ lc responses-store-box)))
             (rec   (hash-get store rid)))
        (cond
         ((not rec) 'not-found)
         ((and (> exp-dom 0)
               (not (= (state-handoff-alist-ref rec 'tenant-domain 1001) exp-dom)))
          'tenant-mismatch)
         (else
          (hash-remove! store rid)
          (atomic-fxbox-fetch-add! (state-handoff-ctrl-evicts-atom ctrl) 1)
          (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store))
          'evicted))))))

;; Bounded secret-free resident response descriptor inventory snapshot.
(def (state-handoff-store-inventory-snapshot gw gen)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (cap  (max 1 (atomic-fxbox-ref (state-handoff-ctrl-max-inventory-atom ctrl)))))
    (with-completion-fifo-gate (.@ lc mtx)
      (let* ((store    (unbox (.@ lc responses-store-box)))
             (sleeping (and (unbox (.@ lc sleeping-box)) #t))
             (total    (hash-length store))
             (out      '())
             (taken    0))
        (hash-for-each
          (lambda (rid rec)
            (when (fx< taken cap)
              (set! taken (fx+ taken 1))
              (set! out
                (cons (list->hash-table
                        `(("response_id"          . ,rid)
                          ("tenant_domain"        . ,(state-handoff-alist-ref rec 'tenant-domain 1001))
                          ("model"                . ,(state-handoff-alist-ref rec 'model (active-serve-default-model-id "qwen4-35b-a3b")))
                          ("previous_response_id" . ,(state-handoff-alist-ref rec 'previous-response-id ""))
                          ("pack_generation"      . ,gen)))
                      out))))
          store)
        (values (reverse out) sleeping total (fx> total taken))))))

;; Wait-free O(1) atomic telemetry snapshot.
(def (state-handoff-telemetry-snapshot gw)
  (let ((ctrl (%ctrl-for-lc (.@ gw lifecycle))))
    `((exports                 . ,(atomic-fxbox-ref (state-handoff-ctrl-exports-atom ctrl)))
      (imports                 . ,(atomic-fxbox-ref (state-handoff-ctrl-imports-atom ctrl)))
      (reimports               . ,(atomic-fxbox-ref (state-handoff-ctrl-reimports-atom ctrl)))
      (evicts                  . ,(atomic-fxbox-ref (state-handoff-ctrl-evicts-atom ctrl)))
      (tamper-rejects          . ,(atomic-fxbox-ref (state-handoff-ctrl-tamper-rejects-atom ctrl)))
      (tenant-conflict-rejects . ,(atomic-fxbox-ref (state-handoff-ctrl-tenant-conflict-rejects-atom ctrl)))
      (firewall-rejects        . ,(atomic-fxbox-ref (state-handoff-ctrl-firewall-rejects-atom ctrl)))
      (evictions               . ,(atomic-fxbox-ref (state-handoff-ctrl-evictions-atom ctrl)))
      (proto-reloads           . ,(atomic-fxbox-ref (state-handoff-ctrl-proto-reloads-atom ctrl)))
      (proto-epoch             . ,(atomic-fxbox-ref (state-handoff-ctrl-proto-epoch-atom ctrl)))
      (stored-count            . ,(atomic-fxbox-ref (state-handoff-ctrl-stored-count-atom ctrl)))
      (max-entries             . ,(atomic-fxbox-ref (state-handoff-ctrl-max-entries-atom ctrl)))
      (max-inventory           . ,(atomic-fxbox-ref (state-handoff-ctrl-max-inventory-atom ctrl))))))
