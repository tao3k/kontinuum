;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Dual-Slot A/B Atomic Manifest Rotation (`primary` +
;;; `previous`), Automatic Cryptographic Fallback & Primary Self-Healing
;;; (`runtime/emmu-kv/features/packstore-ab-rotation/rotation.ss`, `formal contract`,
;;; verified SysML v2 contract).
;;;   Pure Native EMMU Cache + 100% `:std/encoding/json`:
;;;     - Before atomically replacing `<manifest-path>` (Slot A / `primary`),
;;;       verifies the existing primary via `packstore-manifest-verify-doc`
;;;       (FIPS 180-4 SHA-256 `H_dirty` + live `.kpack` generation) and
;;;       atomically rotates it to `<manifest-path>.prev` (Slot B / `previous`,
;;;       via `.tmp -> rename`) so a corrupted or stale primary NEVER poisons
;;;       Slot B.
;;;     - When startup auto-rehydration encounters a corrupted or tampered
;;;       `primary`, automatically validates & restores from `previous` and
;;;       self-heals `primary` atomically on disk; if BOTH slots fail, fails
;;;       closed (`409 both_slots_rejected`) with ZERO partial state leaks!

(export MeshPackstoreAbRotation.
        packstore-ab-prev-path
        packstore-ab-read-file-string
        packstore-ab-write-atomic-bytes!
        packstore-ab-rotate-before-write!
        packstore-ab-self-heal-primary!
        packstore-ab-rotation-contract-admitted?
        (struct-out runtime-packstore-ab-rotation-adapter)
        make-packstore-ab-rotation-iface
        packstore-ab-rotation-fault-count reset-packstore-ab-rotation-fault-count!)

(import :std/interface
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists?)
        :std/sync/atomic)

(def *packstore-ab-rotation-fault-count* (make-atomic-fxbox 0))
(def (packstore-ab-rotation-fault-count) (atomic-fxbox-ref *packstore-ab-rotation-fault-count* (memory-order acquire)))
(def (reset-packstore-ab-rotation-fault-count!) (atomic-fxbox-set! *packstore-ab-rotation-fault-count* 0 (memory-order release)) (void))
(def (%packstore-ab-rotation-record-fault-false! _e) (atomic-fxbox-fetch-add! *packstore-ab-rotation-fault-count* 1 (memory-order relaxed)) #f)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "packstore-ab-rotation missing key" k))))

(.def (MeshPackstoreAbRotation. self)
  cache-engine: 'emmu-cache
  slot-layout:  'dual-slot-ab-atomic-primary-and-previous
  role:         'dual-slot-manifest-rotation-fallback-and-primary-self-healing)

(def (packstore-ab-prev-path mpath)
  (string-append mpath ".prev"))

(def (packstore-ab-read-file-string path)
  (if (not (host-storage-file-exists? path))
    #f
    (with-exception-catcher %packstore-ab-rotation-record-fault-false!
      (lambda ()
        (host-storage-call-with-input-file path
          (lambda (p)
            (let ((out (open-output-string)))
              (let lp ()
                (let ((ch (read-char p)))
                  (unless (eof-object? ch)
                    (write-char ch out)
                    (lp))))
              (get-output-string out))))))))

(def (packstore-ab-write-atomic-bytes! dst-path raw-str)
  (cluster-write-atomic-file! dst-path raw-str "ab"))

;; Atomically rotate a cryptographically verified `primary` manifest to
;; `<mpath>.prev` BEFORE overwriting `primary`. Never promotes an unverified,
;; corrupted, tampered, or generation-stale `primary` into Slot B!
(def (packstore-ab-rotate-before-write! mpath pack-stats-alist)
  (let ((prev-path (packstore-ab-prev-path mpath)))
    (if (not (host-storage-file-exists? mpath))
      `((rotated . #f) (prev-path . ,prev-path) (prev-seal-hex . ""))
      (let* ((raw (packstore-ab-read-file-string mpath))
             (doc (and raw (packstore-manifest-parse-strict raw)))
             (vr  (and doc (packstore-manifest-verify-doc doc pack-stats-alist))))
        (if (and vr (%alist-ref vr 'ok))
          (begin
            (packstore-ab-write-atomic-bytes! prev-path raw)
            `((rotated       . #t)
              (prev-path     . ,prev-path)
              (prev-seal-hex . ,(%alist-ref vr 'manifest-sha256-hex))))
          `((rotated . #f) (prev-path . ,prev-path) (prev-seal-hex . "")))))))

;; After cryptographically verified fallback rehydration from `prev-path`,
;; atomically self-heal the damaged `primary` slot on disk from `prev-path`.
(def (packstore-ab-self-heal-primary! mpath prev-path)
  (let ((raw (packstore-ab-read-file-string prev-path)))
    (if (and raw (> (string-length raw) 0))
      (begin
        (packstore-ab-write-atomic-bytes! mpath raw)
        #t)
      #f)))

;; C11 Formal Contract Admission Wrapper (`formal contract` — verified SysML v2 contract)
(def (packstore-ab-rotation-contract-admitted?
      emmu-native planes-disjoint ab-rotations prev-sealed
      corrupt-fb-ok tamper-fb-ok both-bad-409 partial-leaks crashes
      fb-reh-clusters active-ram-after fb-recalls fb-recall-sys fb-ood-after fb-early-exits
      primary-healed exit-ckpt-ok disk-reads native-json cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector emmu-native planes-disjoint ab-rotations prev-sealed
                      corrupt-fb-ok tamper-fb-ok both-bad-409 partial-leaks crashes
                      fb-reh-clusters active-ram-after fb-recalls fb-recall-sys fb-ood-after fb-early-exits
                      primary-healed exit-ckpt-ok disk-reads native-json cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-packstore-ab-rotation-admitted v) 1)))

(defstruct runtime-packstore-ab-rotation-adapter () final: #t)

(defmethod {prev-path runtime-packstore-ab-rotation-adapter}
  (lambda (_self mpath)
    (packstore-ab-prev-path mpath)))

(defmethod {read-manifest-string runtime-packstore-ab-rotation-adapter}
  (lambda (_self path)
    (packstore-ab-read-file-string path)))

(defmethod {write-atomic-bytes! runtime-packstore-ab-rotation-adapter}
  (lambda (_self dst-path raw-str)
    (packstore-ab-write-atomic-bytes! dst-path raw-str)))

(defmethod {rotate-before-write! runtime-packstore-ab-rotation-adapter}
  (lambda (_self mpath pack-stats-alist)
    (packstore-ab-rotate-before-write! mpath pack-stats-alist)))

(defmethod {self-heal-primary! runtime-packstore-ab-rotation-adapter}
  (lambda (_self mpath prev-path)
    (packstore-ab-self-heal-primary! mpath prev-path)))

(def (make-packstore-ab-rotation-iface)
  (PackstoreAbRotationIface (make-runtime-packstore-ab-rotation-adapter)))
