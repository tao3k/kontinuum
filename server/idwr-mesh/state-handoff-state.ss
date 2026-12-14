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
;;;   - Wait-free O(1) single-authority atomic telemetry shared directly on `lc`.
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
   fifo-tail-box
   fifo-gen-atom
   fifo-gen-tbl)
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

;; ABA-free O(1) FIFO eviction under `(.@ lc mtx)`: trims oldest live entries
;; until `(hash-length store) <= target-max`, skipping stale FIFO entries from
;; earlier evicted lifetimes via monotonic insertion generations.
(def (%evict-fifo-to-cap-locked! ctrl store target-max)
  (let ((gtbl (state-handoff-ctrl-fifo-gen-tbl ctrl)))
    (let lp ()
      (when (fx> (hash-length store) target-max)
        (let ((entry (%fifo-pop! (state-handoff-ctrl-fifo-head-box ctrl)
                                 (state-handoff-ctrl-fifo-tail-box ctrl))))
          (cond
           ((not entry)
            ;; Fallback if external code inserted keys directly into `store`.
            (let ((victim #f))
              (hash-for-each (lambda (k _v) (unless victim (set! victim k))) store)
              (when victim
                (hash-remove! store victim)
                (hash-remove! gtbl victim)
                (atomic-fxbox-fetch-add! (state-handoff-ctrl-evictions-atom ctrl) 1 'acquire-release)
                (lp))))
           ((let* ((old (car entry))
                   (gen (cdr entry))
                   (cur-gen (hash-get gtbl old)))
              (and (hash-key? store old) (eqv? cur-gen gen)))
            (let ((old (car entry)))
              (hash-remove! store old)
              (hash-remove! gtbl old)
              (atomic-fxbox-fetch-add! (state-handoff-ctrl-evictions-atom ctrl) 1 'acquire-release)
              (lp)))
           (else (lp))))))))

(def (%ctrl-for-lc lc)
  (with-completion-fifo-gate %handoff-lc-mu
    (or (hash-get %handoff-lc-tbl lc)
        (with-completion-fifo-gate (.@ lc mtx)
          (let* ((store (unbox (.@ lc responses-store-box)))
                 (gtbl  (make-hash-table))
                 (ctrl  (make-state-handoff-ctrl
                          (.@ lc state-handoff-proto-atomic)
                          (make-atomic-fxbox 1)
                          (make-atomic-fxbox 0)
                          (.@ lc state-exports-atomic)
                          (.@ lc state-imports-atomic)
                          (make-atomic-fxbox 0)
                          (make-atomic-fxbox 0)
                          (.@ lc state-tamper-409-atomic)
                          (make-atomic-fxbox 0)
                          (make-atomic-fxbox 0)
                          (make-atomic-fxbox 0)
                          (make-atomic-fxbox (hash-length store))
                          (make-atomic-fxbox +state-handoff-default-max-entries+)
                          (make-atomic-fxbox +state-handoff-default-max-inventory+)
                          (box '())
                          (box '())
                          (make-atomic-fxbox 0)
                          gtbl)))
            ;; Seed ABA-free FIFO queue with any pre-existing resident response keys
            ;; under `(.@ lc mtx)` to avoid racing with concurrent store writers.
            (hash-for-each
              (lambda (rid _rec)
                (let ((gen (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-fifo-gen-atom ctrl) 1 'acquire-release) 1)))
                  (hash-put! gtbl rid gen)
                  (%fifo-push! (state-handoff-ctrl-fifo-head-box ctrl)
                               (state-handoff-ctrl-fifo-tail-box ctrl)
                               (cons rid gen))))
              store)
            (let lp ()
              (when (fx>= (hash-length %handoff-lc-tbl) +state-handoff-max-tracked-lifecycles+)
                (let ((old (%handoff-lc-fifo-pop! %handoff-lc-fifo-ab)))
                  (when old
                    (hash-remove! %handoff-lc-tbl old)
                    (lp)))))
            (hash-put! %handoff-lc-tbl lc ctrl)
            (%handoff-lc-fifo-push! %handoff-lc-fifo-ab lc)
            ctrl)))))

;; Wait-free fast-path protocol read backed by sole `atomic-box`, with mutex-guarded
;; lazy default initialization when unset.
(def (gateway-state-handoff-proto gw)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (cur  (atomic-box-ref (state-handoff-ctrl-proto-atom ctrl) 'acquire)))
    (or cur
        (with-completion-fifo-gate (.@ lc mtx)
          (or (atomic-box-ref (state-handoff-ctrl-proto-atom ctrl) 'acquire)
              (let ((p (state-handoff-proto-default)))
                (atomic-box-set! (state-handoff-ctrl-proto-atom ctrl) p 'release)
                p))))))

;; Atomically install a validated protocol override and advance `proto-epoch`.
(def (state-handoff-install-proto! gw nxt)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (with-completion-fifo-gate (.@ lc mtx)
      (atomic-box-set! (state-handoff-ctrl-proto-atom ctrl) nxt 'release)
      (atomic-fxbox-fetch-add! (state-handoff-ctrl-proto-reloads-atom ctrl) 1 'acquire-release)
      (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-proto-epoch-atom ctrl) 1 'acquire-release) 1))))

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
    (with-completion-fifo-gate (.@ lc mtx)
      (let ((store (unbox (.@ lc responses-store-box))))
        (atomic-fxbox-set! (state-handoff-ctrl-max-entries-atom ctrl) bounded 'release)
        (%evict-fifo-to-cap-locked! ctrl store bounded)
        (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store) 'release)))
    bounded))

(def (state-handoff-configure-max-inventory! gw cap)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (bounded (if (and (fixnum? cap) (fx>= cap 1)) cap 1)))
    (atomic-fxbox-set! (state-handoff-ctrl-max-inventory-atom ctrl) bounded 'release)
    bounded))

(def (state-handoff-record-firewall-reject! gw)
  (let ((ctrl (%ctrl-for-lc (.@ gw lifecycle))))
    (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-firewall-rejects-atom ctrl) 1 'acquire-release) 1)))

(def (state-handoff-record-tamper-reject! gw)
  (let ((ctrl (%ctrl-for-lc (.@ gw lifecycle))))
    (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-tamper-rejects-atom ctrl) 1 'acquire-release) 1)))

;; Synchronized sleep-state + resident-record lookup for state export.
(def (state-handoff-store-export-lookup gw rid)
  (let ((lc (.@ gw lifecycle)))
    (with-completion-fifo-gate (.@ lc mtx)
      (values (fx> (atomic-fxbox-ref (.@ lc sleep-word-atomic) 'acquire) 0)
              (hash-get (unbox (.@ lc responses-store-box)) rid)))))

(def (state-handoff-record-export! gw)
  (let ((ctrl (%ctrl-for-lc (.@ gw lifecycle))))
    (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-exports-atom ctrl) 1 'acquire-release) 1)))

;; Atomic cross-tenant overwrite firewall + bounded ABA-free FIFO resident store import.
;; Returns 'imported, 'reimported, 'tenant-conflict, or 'invalid-tenant-domain.
(def (state-handoff-store-import! gw rid dom rec)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (if (or (not (fixnum? dom)) (fx<= dom 0))
      (begin
        (atomic-fxbox-fetch-add! (state-handoff-ctrl-firewall-rejects-atom ctrl) 1 'acquire-release)
        'invalid-tenant-domain)
      (with-completion-fifo-gate (.@ lc mtx)
        (let* ((store    (unbox (.@ lc responses-store-box)))
               (existing (hash-get store rid))
               (cap      (fxmax 1 (atomic-fxbox-ref (state-handoff-ctrl-max-entries-atom ctrl) 'acquire))))
          (cond
           ((and existing
                 (not (= (state-handoff-alist-ref existing 'tenant-domain -1) dom)))
            (atomic-fxbox-fetch-add! (state-handoff-ctrl-tenant-conflict-rejects-atom ctrl) 1 'acquire-release)
            'tenant-conflict)
           (existing
            (hash-put! store rid rec)
            (atomic-fxbox-fetch-add! (state-handoff-ctrl-imports-atom ctrl) 1 'acquire-release)
            (atomic-fxbox-fetch-add! (state-handoff-ctrl-reimports-atom ctrl) 1 'acquire-release)
            (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store) 'release)
            'reimported)
           (else
            ;; Evict oldest live resident entries until `hash-length(store) <= cap - 1`.
            (%evict-fifo-to-cap-locked! ctrl store (fx- cap 1))
            (hash-put! store rid rec)
            (let ((gen (fx+ (atomic-fxbox-fetch-add! (state-handoff-ctrl-fifo-gen-atom ctrl) 1 'acquire-release) 1)))
              (hash-put! (state-handoff-ctrl-fifo-gen-tbl ctrl) rid gen)
              (%fifo-push! (state-handoff-ctrl-fifo-head-box ctrl)
                           (state-handoff-ctrl-fifo-tail-box ctrl)
                           (cons rid gen)))
            (atomic-fxbox-fetch-add! (state-handoff-ctrl-imports-atom ctrl) 1 'acquire-release)
            (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store) 'release)
            'imported)))))))

;; Unwind-safe tenant-verified resident state eviction.
;; `exp-dom == 0` is admin wildcard; negative or non-fixnum `exp-dom` fails closed.
;; Returns 'evicted, 'not-found, or 'tenant-mismatch.
(def (state-handoff-store-evict! gw rid exp-dom)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc)))
    (with-completion-fifo-gate (.@ lc mtx)
      (let* ((store (unbox (.@ lc responses-store-box)))
             (rec   (hash-get store rid)))
        (cond
         ((not rec) 'not-found)
         ((or (not (fixnum? exp-dom))
              (fx< exp-dom 0)
              (and (fx> exp-dom 0)
                   (not (= (state-handoff-alist-ref rec 'tenant-domain -1) exp-dom))))
          'tenant-mismatch)
         (else
          (hash-remove! store rid)
          (hash-remove! (state-handoff-ctrl-fifo-gen-tbl ctrl) rid)
          (atomic-fxbox-fetch-add! (state-handoff-ctrl-evicts-atom ctrl) 1 'acquire-release)
          (atomic-fxbox-set! (state-handoff-ctrl-stored-count-atom ctrl) (hash-length store) 'release)
          'evicted))))))

;; Bounded secret-free resident response descriptor inventory snapshot.
(def (state-handoff-store-inventory-snapshot gw gen)
  (let* ((lc   (.@ gw lifecycle))
         (ctrl (%ctrl-for-lc lc))
         (cap  (fxmax 1 (atomic-fxbox-ref (state-handoff-ctrl-max-inventory-atom ctrl) 'acquire))))
    (with-completion-fifo-gate (.@ lc mtx)
      (let* ((store    (unbox (.@ lc responses-store-box)))
             (sleeping (fx> (atomic-fxbox-ref (.@ lc sleep-word-atomic) 'acquire) 0))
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
    `((exports                 . ,(atomic-fxbox-ref (state-handoff-ctrl-exports-atom ctrl) 'acquire))
      (imports                 . ,(atomic-fxbox-ref (state-handoff-ctrl-imports-atom ctrl) 'acquire))
      (reimports               . ,(atomic-fxbox-ref (state-handoff-ctrl-reimports-atom ctrl) 'acquire))
      (evicts                  . ,(atomic-fxbox-ref (state-handoff-ctrl-evicts-atom ctrl) 'acquire))
      (tamper-rejects          . ,(atomic-fxbox-ref (state-handoff-ctrl-tamper-rejects-atom ctrl) 'acquire))
      (tenant-conflict-rejects . ,(atomic-fxbox-ref (state-handoff-ctrl-tenant-conflict-rejects-atom ctrl) 'acquire))
      (firewall-rejects        . ,(atomic-fxbox-ref (state-handoff-ctrl-firewall-rejects-atom ctrl) 'acquire))
      (evictions               . ,(atomic-fxbox-ref (state-handoff-ctrl-evictions-atom ctrl) 'acquire))
      (proto-reloads           . ,(atomic-fxbox-ref (state-handoff-ctrl-proto-reloads-atom ctrl) 'acquire))
      (proto-epoch             . ,(atomic-fxbox-ref (state-handoff-ctrl-proto-epoch-atom ctrl) 'acquire))
      (stored-count            . ,(atomic-fxbox-ref (state-handoff-ctrl-stored-count-atom ctrl) 'acquire))
      (max-entries             . ,(atomic-fxbox-ref (state-handoff-ctrl-max-entries-atom ctrl) 'acquire))
      (max-inventory           . ,(atomic-fxbox-ref (state-handoff-ctrl-max-inventory-atom ctrl) 'acquire)))))
