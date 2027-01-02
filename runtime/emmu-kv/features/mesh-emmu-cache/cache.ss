;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Native EMMU Cache Engine for Production 8D Dual-Model
;;; (`42.66 GiB`) Serving Gateway (`runtime feature module`,
;;; runtime feature contract, 206-Mutant Milestone!).
;;;   Pure Native Kontinuum Epistemic MMU Cache (`emmu_cache_native_only == 1`):
;;;     - 128B-disjoint Dual-Plane EMMU Arena (Plane A P-core Seqlock Read +
;;;       Plane B E-core Control, Shadow Pricing, DRed & Thermodynamic Phase)
;;;     - FIPS 180-4 SHA-256 Split-Merkle `H_spine[32]` session identity
;;;     - ARM64 NEON 128-bit Ghost-Resonance Scanner over Plane A
;;;     - SRFI-226 16-byte Virtual Capability O(1) Session Fork (0 GPU ptrs)
;;;     - Tier-3 Single-mmap Content-Addressed PackStore (Tiered Symbolic
;;;       Escape Park, tenant-scoped blob dedup, 0-syscall deterministic recall,
;;;       DRed tombstone retraction & crash-atomic generational compaction)
;;;     - Online Session-Context `V_24` Spectral Basis rebuilt directly from
;;;       EMMU Cache spectral heads (`0` disk GGUF reads!).

(export
  (import: "types.ss")
  make-mesh-emmu-cache-iface
 UnifiedMeshEmmuCache.
        open-mesh-emmu-cache!
        close-mesh-emmu-cache!
        emmu-cache-publish-turn!
        emmu-cache-fork-session!
        emmu-cache-park-session!
        emmu-cache-recall-session!
        emmu-cache-compact-session!
        emmu-cache-retract-session-only!
        emmu-cache-compact-pack-now!
        emmu-cache-rehydrate-symbolic-entry!
        emmu-cache-pack-stats-alist
        emmu-cache-get-session
        emmu-cache-next-dred-epoch!
        emmu-cache-record-tenant-reject!
        emmu-cache-telemetry-alist
        mesh-emmu-cache-contract-admitted?
        mesh-emmu-cache-fault-count reset-mesh-emmu-cache-fault-count!)

(import :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        "types.ss"
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode-prefix)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops ascii-string->u8 f32vector-copy u8vector-copy)
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-delete-file host-storage-file-exists?)
        :std/sync/atomic)

(def *mesh-emmu-cache-fault-count* (make-atomic-fxbox 0))
(def (mesh-emmu-cache-fault-count) (atomic-fxbox-ref *mesh-emmu-cache-fault-count* (memory-order acquire)))
(def (reset-mesh-emmu-cache-fault-count!) (atomic-fxbox-set! *mesh-emmu-cache-fault-count* 0 (memory-order release)) (void))
(def (%mesh-emmu-cache-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-emmu-cache-fault-count* 1 (memory-order relaxed)) #f)

(def EMMU-CACHE-N-HEADS 24)
(def EMMU-CACHE-SEAM-ELEMS 64)
(def EMMU-CACHE-TIER-SLOW-FP16 4)
(def EMMU-CACHE-GHOST-MAX-HAMMING 32)
(def EMMU-CACHE-SPEC-RANK 24)

(def (%str->u8 s) (ascii-string->u8 s))

(def (%u8->hex v max-bytes) (hex-encode-prefix v max-bytes))

(def (%compute-ghost-sig16 wemb wave hdim)
  (let ((gh (make-u8vector 16 0))
        (tcnt (min wave EMMU-CACHE-N-HEADS)))
    (let lp-byte ((bi 0))
      (when (< bi 16)
        (let lp-bit ((k 0) (acc 0))
          (if (>= k 8)
            (begin
              (u8vector-set! gh bi acc)
              (lp-byte (+ bi 1)))
            (let* ((bit-idx (+ (* bi 8) k))
                   (col (modulo (* bit-idx 13) hdim))
                   (s (let lp-t ((t 0) (sum 0.0))
                        (if (>= t tcnt)
                          sum
                          (lp-t (+ t 1) (+ sum (f32vector-ref wemb (+ (* t hdim) col)))))))
                   (bval (if (>= s 0.0) (arithmetic-shift 1 k) 0)))
              (lp-bit (+ k 1) (bitwise-ior acc bval)))))))
    gh))

(def (%extract-emmu-heads-and-seam wemb wave hdim)
  (let* ((nh EMMU-CACHE-N-HEADS)
         (heads (make-f32vector (* nh hdim) 0.0))
         (seam  (make-f32vector EMMU-CACHE-SEAM-ELEMS 0.0)))
    (let lp-h ((h 0))
      (when (< h nh)
        (let ((src-t (modulo h wave)))
          (let lp-j ((j 0))
            (when (< j hdim)
              (f32vector-set! heads (+ (* h hdim) j)
                              (f32vector-ref wemb (+ (* src-t hdim) j)))
              (lp-j (+ j 1)))))
        (lp-h (+ h 1))))
    (let lp-s ((i 0))
      (when (< i EMMU-CACHE-SEAM-ELEMS)
        (f32vector-set! seam i (f32vector-ref heads (modulo (* i 29) (* nh hdim))))
        (lp-s (+ i 1))))
    (values heads seam)))

(def (%copy-f32 v) (f32vector-copy v))
(def (%copy-u8 v)  (u8vector-copy v))

(.def (UnifiedMeshEmmuCache. self)
  cache-engine: 'emmu-cache
  role:         'dual-plane-arena-plus-tier3-packstore-native-emmu-cache)

(def (open-mesh-emmu-cache! p-pack-path
                                  arena-cap: (p-cap 64)
                                  pack-bytes: (p-pack-bytes (* 16 1024 1024))
                                  fresh?: (p-fresh? #t))
  (when (and p-fresh? (host-storage-file-exists? p-pack-path))
    (with-exception-catcher %mesh-emmu-cache-record-fault-false! (lambda () (host-storage-delete-file p-pack-path))))
  (let* ((arena (emmu-arena-create-direct p-cap))
         (_     (unless arena (error "EMMU Cache: arena create failed")))
         (disj  (emmu-planes-disjoint-direct arena))
         (_     (unless (= disj 1) (error "EMMU Cache: Plane A/B not 128B-disjoint")))
         (pack  (packstore-open p-pack-path 256 1024 p-pack-bytes))
         (_     (unless pack
                  (emmu-arena-free-direct! arena)
                  (error "EMMU Cache: PackStore open failed" p-pack-path)))
         (ps0   (make-u64vector 10 0))
         (_     (packstore-stats! pack ps0))
         (gen0  (max 1 (u64vector-ref ps0 0))))
    (.o (:: @ UnifiedMeshEmmuCache.)
        pack-path:      p-pack-path
        arena-cap:      p-cap
        arena-box:      (make-atomic-box arena)
        pack-box:       (make-atomic-box pack)
        next-slot-box:  (make-atomic-box 0)
        dred-epoch-box: (make-atomic-box 1)
        sessions-gate:  (make-completion-fifo-gate 'mesh-emmu-cache-sessions)
        sessions:       (make-table)
        stats:          (make-atomic-fx-vector
                         1                    ;; 0: emmu-cache-native-only (1 = pure EMMU Cache)
                         disj                 ;; 1: planes-disjoint (1)
                         0                    ;; 2: emmu-publishes
                         0                    ;; 3: emmu-ghost-scans
                         0                    ;; 4: emmu-ghost-hits
                         0                    ;; 5: emmu-forks
                         0                    ;; 6: emmu-parks
                         0                    ;; 7: emmu-recalls
                         (u64vector-ref ps0 3) ;; 8: pack-dedup-hits
                         (u64vector-ref ps0 6) ;; 9: pack-dedup-saved-bytes
                         0                    ;; 10: pack-restore-syscalls (ALWAYS 0!)
                         0                    ;; 11: pack-compacts
                         gen0                 ;; 12: pack-generation
                         (u64vector-ref ps0 2) ;; 13: pack-retracted-after
                         0                    ;; 14: tenant-rejects
                         0                    ;; 15: active-liquid-scopes
                         0                    ;; 16: parked-symbolic-scopes
                         ))))

(def (close-mesh-emmu-cache! ec)
  (let ((ents (with-completion-fifo-gate (.@ ec sessions-gate)
                (let ((acc '()))
                  (table-for-each
                    (lambda (_k ent) (set! acc (cons ent acc)))
                    (.@ ec sessions))
                  acc))))
    (for-each
      (lambda (ent)
        (let ((sb (atomic-box-take! (.@ ent sb-box))))
          (when sb (close-spectral-bank! sb))))
      ents))
  (let ((p (atomic-box-take! (.@ ec pack-box))))
    (when p (packstore-close! p)))
  (let ((a (atomic-box-take! (.@ ec arena-box))))
    (when a (emmu-arena-free-direct! a))))

(def (%alloc-slot! ec)
  (let ((cell (.@ ec next-slot-box))
        (cap  (.@ ec arena-cap)))
    (let lp ()
      (let ((s (atomic-box-ref cell (memory-order acquire))))
        (when (>= s cap)
          (error "EMMU Cache: arena capacity exhausted" s))
        (if (eq? (atomic-box-compare-and-swap! cell s (+ s 1) (memory-order acquire-release)) s)
          s
          (lp))))))

(def (%recount-phases! ec)
  (let ((liq 0) (sym 0))
    (with-completion-fifo-gate (.@ ec sessions-gate)
      (table-for-each
        (lambda (_k ent)
          (let ((ph (atomic-box-ref (.@ ent phase-box))))
            (cond ((eq? ph 'liquid)   (set! liq (+ liq 1)))
                  ((eq? ph 'symbolic) (set! sym (+ sym 1))))))
        (.@ ec sessions)))
    (atomic-fx-vector-set! (.@ ec stats) 15 liq)
    (atomic-fx-vector-set! (.@ ec stats) 16 sym)))

(def (%make-entry p-sid p-dom p-model p-hdim p-slot p-gen p-hsp p-phsp p-gh p-heads p-seam p-sb)
  (.o session-id:       p-sid
      domain:           p-dom
      model-id:         p-model
      hidden-dim:       p-hdim
      slot-idx:         p-slot
      epoch-box:        (make-atomic-box p-gen)
      phase-box:        (make-atomic-box 'liquid)
      turn-box:         (make-atomic-box 1)
      h-spine-box:      (make-atomic-box p-hsp)
      parent-sp-box:    (make-atomic-box p-phsp)
      ghost-box:        (make-atomic-box p-gh)
      heads-box:        (make-atomic-box p-heads)
      seam-box:         (make-atomic-box p-seam)
      sb-box:           (make-atomic-box p-sb)
      verified-hsp-box: (make-atomic-box #f)
      verified-hds-box: (make-atomic-box (if p-heads (%copy-f32 p-heads) #f))
      packed-hsp-box:   (make-atomic-box #f)))

(def (emmu-cache-get-session ec session-id)
  (with-completion-fifo-gate (.@ ec sessions-gate)
    (table-ref (.@ ec sessions) session-id #f)))

(def (emmu-cache-next-dred-epoch! ec)
  (atomic-box-update! (.@ ec dred-epoch-box) (lambda (cur) (+ cur 1))))

(def (emmu-cache-record-tenant-reject! ec)
  (atomic-fx-vector-add! (.@ ec stats) 14 1))

(def (emmu-cache-pack-stats-alist ec)
  (let ((pack (atomic-box-ref (.@ ec pack-box)))
        (ps   (make-u64vector 10 0)))
    (when pack (packstore-stats! pack ps))
    `((generation        . ,(u64vector-ref ps 0))
      (live-entries      . ,(u64vector-ref ps 1))
      (retracted-entries . ,(u64vector-ref ps 2))
      (dedup-hits        . ,(u64vector-ref ps 3))
      (unique-blobs      . ,(u64vector-ref ps 4))
      (restore-syscalls  . ,(u64vector-ref ps 5))
      (dedup-saved-bytes . ,(u64vector-ref ps 6))
      (unique-bytes      . ,(u64vector-ref ps 7))
      (arena-used-bytes  . ,(u64vector-ref ps 8))
      (total-file-bytes  . ,(u64vector-ref ps 9)))))

;; Rehydrate a parked Tiered Symbolic EMMU Cache entry from durable metadata
;; backed by an existing reopened Tier-3 Single-mmap `.kpack` file (`0` RAM
;; `V_24` banks allocated, `0` disk GGUF reads!).
(def (emmu-cache-rehydrate-symbolic-entry! ec session-id tenant-domain model-id hdim hsp32 parent-sp ghost16)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (slot  (%alloc-slot! ec))
         (gen   (emmu-publish-direct! arena slot hsp32 ghost16 dom 64 2000 0 (+ slot 1) (+ slot 100)))
         (vok   (if (> gen 0) (emmu-verify-milestone-direct! arena slot) 0))
         (eok   (if (= vok 1) (emmu-symbolic-escape-direct! arena slot 1 (+ slot 1000)) 0)))
    (unless (= eok 1)
      (error "EMMU Cache: symbolic rehydrate failed" session-id dom))
    (let ((ent (%make-entry session-id dom model-id hdim slot gen
                            (%copy-u8 hsp32)
                            (if (and parent-sp (> (u8vector-length parent-sp) 0))
                              (%copy-u8 parent-sp)
                              (make-u8vector 0))
                            (%copy-u8 ghost16)
                            #f #f #f)))
      (atomic-box-set! (.@ ent phase-box) 'symbolic)
      (atomic-box-set! (.@ ent packed-hsp-box) (%copy-u8 hsp32))
      (with-completion-fifo-gate (.@ ec sessions-gate)
        (table-set! (.@ ec sessions) session-id ent))
      (%recount-phases! ec)
      `((ok . #t) (session-id . ,session-id) (slot-idx . ,slot)
        (epoch-gen . ,gen) (h-spine-hex . ,(%u8->hex hsp32 8))))))

;; Publish or update a live 8D turn in EMMU Cache (auto-recalls if parked!).
;; Returns alist: (spectral-bank, slot-idx, epoch-gen, h-spine-hex, ghost-hit, phase, emmu-native).
(def (emmu-cache-publish-turn! ec session-id tenant-domain model-id wemb wave hdim prompt-text)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (st    (.@ ec stats))
          (dom   (if (> tenant-domain 0) tenant-domain 1001))
          (ent0  (emmu-cache-get-session ec session-id)))
    ;; Auto-recall if previously parked in Tier-3 PackStore!
    (when (and ent0 (eq? (atomic-box-ref (.@ ent0 phase-box)) 'symbolic))
      (let ((rr (emmu-cache-recall-session! ec session-id dom)))
        (unless (cdr (assoc 'ok rr))
          (error "EMMU Cache: auto-recall denied" session-id dom))))
    ;; 1. Compute 128-bit Ghost Signature + ARM64 NEON Plane-A Ghost Resonance Scan
    (let* ((gh     (%compute-ghost-sig16 wemb wave hdim))
           (gout   (make-u32vector 5 0))
           (_      (emmu-ghost-scan-direct arena gh dom EMMU-CACHE-GHOST-MAX-HAMMING gout))
           (gh-hit (u32vector-ref gout 0))
           (gh-ham (u32vector-ref gout 2)))
      (atomic-fx-vector-add! st 3 1)
      (when (= gh-hit 1) (atomic-fx-vector-add! st 4 1))
      (let-values (((heads seam) (%extract-emmu-heads-and-seam wemb wave hdim)))
        (if ent0
          ;; Existing live session: reuse stable V_24 spectral basis for OOD detection,
          ;; bump Split-Merkle publish + Plane-B shadow pricing sweep + P-core read check.
          (let* ((turn (atomic-box-update! (.@ ent0 turn-box) (lambda (cur) (+ cur 1))))
                 (slot (.@ ent0 slot-idx))
                 (sig  (%str->u8 (string-append session-id ":" model-id ":t" (number->string turn))))
                 (bdy  (%str->u8 prompt-text))
                 (hsp  (make-u8vector 32 0))
                 (hdr  (make-u8vector 32 0))
                 (_    (emmu-split-merkle-pure! dom sig (u8vector-length sig)
                                                 bdy (u8vector-length bdy) (make-u8vector 0) 0 hsp hdr))
                 (gen  (emmu-publish-direct! arena slot hsp gh dom 64 2000 0 (+ slot 1) (+ slot 100)))
                 (_    (emmu-pricing-sweep-direct! arena slot 128 500 (* EMMU-CACHE-N-HEADS hdim 2) 1.0 0.85))
                 (rsp  (make-u8vector 32 0))
                 (rm4  (make-u32vector 4 0))
                 (rok  (emmu-pcore-read-direct arena slot dom 8 rsp rm4)))
            (unless (and (> gen 0) (= rok 1))
              (error "EMMU Cache: turn publish/pcore-read failed" session-id))
            (atomic-box-set! (.@ ent0 epoch-box) gen)
            (atomic-box-set! (.@ ent0 h-spine-box) hsp)
            (atomic-box-set! (.@ ent0 ghost-box) gh)
            (atomic-box-set! (.@ ent0 heads-box) heads)
            (atomic-box-set! (.@ ent0 seam-box) seam)
            (atomic-fx-vector-add! st 2 1)
            (let ((sb (or (atomic-box-ref (.@ ent0 sb-box))
                          (let ((nsb (build-spectral-basis-only! wemb wave hdim EMMU-CACHE-SPEC-RANK)))
                            (atomic-box-update! (.@ ent0 sb-box) (lambda (cur) (or cur nsb)))))))
              `((spectral-bank . ,sb)
                (slot-idx      . ,slot)
                (epoch-gen     . ,gen)
                (h-spine-hex   . ,(%u8->hex hsp 8))
                (ghost-hit     . ,gh-hit)
                (ghost-hamming . ,gh-ham)
                (phase         . "liquid")
                (emmu-native   . 1))))
          ;; Fresh session: allocate EMMU slot, Split-Merkle publish, build online V_24 from wavefront!
          (let* ((slot (%alloc-slot! ec))
                 (sig  (%str->u8 (string-append session-id ":" model-id ":t1")))
                 (bdy  (%str->u8 prompt-text))
                 (hsp  (make-u8vector 32 0))
                 (hdr  (make-u8vector 32 0))
                 (_    (emmu-split-merkle-pure! dom sig (u8vector-length sig)
                                                 bdy (u8vector-length bdy) (make-u8vector 0) 0 hsp hdr))
                 (gen  (emmu-publish-direct! arena slot hsp gh dom 64 2000 0 (+ slot 1) (+ slot 100)))
                 (_    (emmu-pricing-sweep-direct! arena slot 128 500 (* EMMU-CACHE-N-HEADS hdim 2) 1.0 0.85))
                 (rsp  (make-u8vector 32 0))
                 (rm4  (make-u32vector 4 0))
                 (rok  (emmu-pcore-read-direct arena slot dom 8 rsp rm4))
                 (sb   (build-spectral-basis-only! wemb wave hdim EMMU-CACHE-SPEC-RANK))
                 (ent  (%make-entry session-id dom model-id hdim slot gen hsp (make-u8vector 0)
                                    gh heads seam sb)))
            (unless (and (> gen 0) (= rok 1))
              (error "EMMU Cache: fresh publish/pcore-read failed" session-id))
            (with-completion-fifo-gate (.@ ec sessions-gate)
              (table-set! (.@ ec sessions) session-id ent))
            (atomic-fx-vector-add! st 2 1)
            (%recount-phases! ec)
            `((spectral-bank . ,sb)
              (slot-idx      . ,slot)
              (epoch-gen     . ,gen)
              (h-spine-hex   . ,(%u8->hex hsp 8))
              (ghost-hit     . ,gh-hit)
              (ghost-hamming . ,gh-ham)
              (phase         . "liquid")
              (emmu-native   . 1))))))))

;; O(1) SRFI-226 Virtual Capability Session Fork (0 raw GPU pointers, native EMMU Cache!).
(def (emmu-cache-fork-session! ec parent-sid child-sid tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (st    (.@ ec stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (pent  (emmu-cache-get-session ec parent-sid)))
    (cond
     ((not pent) `((ok . #f) (status . 404) (error . "parent_session_not_found")))
     ((not (= (.@ pent domain) dom))
      (atomic-fx-vector-add! st 14 1)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (eq? (atomic-box-ref (.@ pent phase-box)) 'liquid))
      `((ok . #f) (status . 409) (error . "parent_not_liquid")))
     (else
      (let* ((cap3 (make-u32vector 3 0))
             (sok  (emmu-cap-suspend-direct arena (.@ pent slot-idx) cap3))
             (rph  (if (= sok 1)
                     (emmu-cap-resume-direct arena (u32vector-ref cap3 0)
                                                   (u32vector-ref cap3 1) dom)
                     -1)))
        (if (< rph 0)
          (begin
            (atomic-fx-vector-add! st 14 1)
            `((ok . #f) (status . 403) (error . "cap_resume_denied")))
          (let* ((cslot  (%alloc-slot! ec))
                 (phsp   (%copy-u8 (atomic-box-ref (.@ pent h-spine-box))))
                 (cgh    (%copy-u8 (atomic-box-ref (.@ pent ghost-box))))
                 (csig   (%str->u8 (string-append child-sid ":fork-of:" parent-sid)))
                 (cbdy   (%str->u8 (string-append "cap-gen:" (number->string (u32vector-ref cap3 1)))))
                 (chsp   (make-u8vector 32 0))
                 (chdr   (make-u8vector 32 0))
                 (_      (emmu-split-merkle-pure! dom csig (u8vector-length csig)
                                                   cbdy (u8vector-length cbdy) phsp 1 chsp chdr))
                 (cgen   (emmu-publish-direct! arena cslot chsp cgh dom 64 2000 1 (+ cslot 1) (+ cslot 100)))
                 (cheads (%copy-f32 (atomic-box-ref (.@ pent heads-box))))
                 (cseam  (%copy-f32 (atomic-box-ref (.@ pent seam-box))))
                 (csb    (build-spectral-basis-only! cheads EMMU-CACHE-N-HEADS
                                                     (.@ pent hidden-dim) EMMU-CACHE-SPEC-RANK))
                 (cent   (%make-entry child-sid dom (.@ pent model-id) (.@ pent hidden-dim)
                                      cslot cgen chsp phsp cgh cheads cseam csb)))
            (with-completion-fifo-gate (.@ ec sessions-gate)
              (table-set! (.@ ec sessions) child-sid cent))
            (atomic-fx-vector-add! st 2 1)
            (atomic-fx-vector-add! st 5 1)
            (%recount-phases! ec)
            `((ok . #t) (status . 200) (child-session . ,child-sid)
              (slot-idx . ,cslot) (epoch-gen . ,cgen)
              (parent-cap-gen . ,(u32vector-ref cap3 1))
              (h-spine-hex . ,(%u8->hex chsp 8))))))))))

;; Verified Tiered Symbolic Escape: Park session heads into Tier-3 Single-mmap PackStore
;; (content-addressed tenant-scoped dedup + CRC32C) and free live in-RAM spectral bank!
(def (emmu-cache-park-session! ec session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (st    (.@ ec stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (atomic-fx-vector-add! st 14 1)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (atomic-box-try-transition! (.@ ent phase-box) 'liquid 'parking))
      `((ok . #f) (status . 409) (error . "session_not_liquid")))
     (else
      (let* ((slot   (.@ ent slot-idx))
             (hdim   (.@ ent hidden-dim))
             (hsp    (atomic-box-ref (.@ ent h-spine-box)))
             (phsp-p (atomic-box-ref (.@ ent packed-hsp-box)))
             (same-packed? (and phsp-p (equal? phsp-p hsp)))
             (tiers  (make-u8vector EMMU-CACHE-N-HEADS EMMU-CACHE-TIER-SLOW-FP16))
             (pstat  (make-u64vector 10 0))
             (vok    (emmu-verify-milestone-direct! arena slot))
             (pok    (if same-packed?
                       (begin (packstore-stats! pack pstat) 1)
                       (packstore-put! pack dom
                                             hsp
                                             (atomic-box-ref (.@ ent parent-sp-box))
                                             (atomic-box-ref (.@ ent ghost-box))
                                             tiers
                                             (atomic-box-ref (.@ ent heads-box))
                                             EMMU-CACHE-N-HEADS hdim
                                             (atomic-box-ref (.@ ent seam-box))
                                             EMMU-CACHE-SEAM-ELEMS pstat)))
             (eok    (if (and (= vok 1) (= pok 1))
                       (emmu-symbolic-escape-direct! arena slot 1 (+ slot 1000))
                       0)))
        (if (= eok 1)
          (begin
            (unless same-packed?
              (atomic-box-swap! (.@ ent packed-hsp-box) (%copy-u8 hsp) (memory-order acquire-release)))
            ;; Free live RAM spectral basis & heads (phys_pinned = 0!)
            (let ((sb (atomic-box-take! (.@ ent sb-box))))
              (when sb (close-spectral-bank! sb)))
            (atomic-box-take! (.@ ent heads-box))
            (atomic-box-take! (.@ ent seam-box))
            (atomic-box-try-transition! (.@ ent phase-box) 'parking 'symbolic)
            (atomic-fx-vector-add! st 6 1)
            (atomic-fx-vector-set! st 8 (u64vector-ref pstat 3))
            (atomic-fx-vector-set! st 9 (u64vector-ref pstat 6))
            (atomic-fx-vector-set! st 12 (u64vector-ref pstat 0))
            (%recount-phases! ec)
            `((ok . #t) (status . 200) (session-id . ,session-id) (phase . "symbolic")
              (live-entries . ,(u64vector-ref pstat 1))
              (dedup-hits . ,(u64vector-ref pstat 3))
              (dedup-saved-bytes . ,(u64vector-ref pstat 6))
              (unique-blobs . ,(u64vector-ref pstat 4))))
          (begin
            (atomic-box-try-transition! (.@ ent phase-box) 'parking 'liquid)
            `((ok . #f) (status . 500) (error . "symbolic_escape_or_pack_put_failed")))))))))

;; Zero-syscall (`restore_syscalls == 0`) deterministic H_spine recall from Tier-3 PackStore!
(def (emmu-cache-recall-session! ec session-id tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (st    (.@ ec stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec session-id)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (atomic-fx-vector-add! st 14 1)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     ((not (atomic-box-try-transition! (.@ ent phase-box) 'symbolic 'recalling))
      `((ok . #f) (status . 409) (error . "session_not_symbolic")))
     (else
      (let* ((slot  (.@ ent slot-idx))
             (hdim  (.@ ent hidden-dim))
             (ohds  (make-f32vector (* EMMU-CACHE-N-HEADS hdim) 0.0))
             (oseam (make-f32vector EMMU-CACHE-SEAM-ELEMS 0.0))
             (pstat (make-u64vector 10 0))
             (rok   (packstore-restore! pack dom
                                              (atomic-box-ref (.@ ent h-spine-box))
                                              (make-u8vector 0)
                                              (make-f32vector 0)
                                              ohds EMMU-CACHE-N-HEADS hdim
                                              oseam EMMU-CACHE-SEAM-ELEMS pstat))
             (dok   (if (= rok 1)
                      (emmu-deterministic-recall-direct! arena slot
                                                        (atomic-box-ref (.@ ent h-spine-box)) (+ slot 1))
                      0)))
        (if (= dok 1)
          (let ((sb (build-spectral-basis-only! ohds EMMU-CACHE-N-HEADS hdim EMMU-CACHE-SPEC-RANK)))
            (atomic-box-set! (.@ ent heads-box) ohds)
            (atomic-box-set! (.@ ent seam-box) oseam)
            (atomic-box-replace! (.@ ent sb-box) sb close-spectral-bank!)
            (atomic-box-try-transition! (.@ ent phase-box) 'recalling 'liquid)
            (atomic-fx-vector-add! st 7 1)
            (atomic-fx-vector-add! st 10 (u64vector-ref pstat 5))
            (%recount-phases! ec)
            `((ok . #t) (status . 200) (session-id . ,session-id) (phase . "liquid")
              (restore-syscalls . ,(u64vector-ref pstat 5))
              (h-spine-hex . ,(%u8->hex (atomic-box-ref (.@ ent h-spine-box)) 8))))
          (begin
            (atomic-box-try-transition! (.@ ent phase-box) 'recalling 'symbolic)
            (atomic-fx-vector-add! st 14 1)
            `((ok . #f) (status . 403) (error . "pack_restore_denied")))))))))

;; DRed Retraction + Crash-Atomic Generational Compaction (`generation += 1`, `retracted == 0`).
(def (emmu-cache-compact-session! ec retract-sid tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (st    (.@ ec stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec retract-sid)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (atomic-fx-vector-add! st 14 1)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     (else
      (let* ((ep    (atomic-box-update! (.@ ec dred-epoch-box) (lambda (cur) (+ cur 1))))
             (_     (emmu-dred-invalidate-direct! arena (.@ ent slot-idx) ep))
             (_     (atomic-box-set! (.@ ent packed-hsp-box) #f))
             (rok   (packstore-dred-retract! pack dom (atomic-box-ref (.@ ent h-spine-box))))
             (pstat (make-u64vector 10 0))
             (cok   (if (= rok 1) (packstore-compact! pack pstat) 0)))
        (if (= cok 1)
          (begin
            (let ((sb (atomic-box-take! (.@ ent sb-box))))
              (when sb (close-spectral-bank! sb)))
            (atomic-box-set! (.@ ent heads-box) #f)
            (atomic-box-set! (.@ ent seam-box) #f)
            (atomic-box-set! (.@ ent phase-box) 'retracted)
            (atomic-fx-vector-add! st 11 1)
            (atomic-fx-vector-set! st 12 (u64vector-ref pstat 0))
            (atomic-fx-vector-set! st 13 (u64vector-ref pstat 2))
            (%recount-phases! ec)
            `((ok . #t) (status . 200) (retracted-session . ,retract-sid)
              (generation . ,(u64vector-ref pstat 0))
              (live-entries . ,(u64vector-ref pstat 1))
              (retracted-entries . ,(u64vector-ref pstat 2))))
          `((ok . #f) (status . 500) (error . "dred_retract_or_compact_failed"))))))))

;; DRed Retraction WITHOUT immediate compaction (accumulates tombstones for
;; threshold-driven `--auto-compact-retracted-threshold N` compaction).
(def (emmu-cache-retract-session-only! ec retract-sid tenant-domain)
  (let* ((arena (atomic-box-ref (.@ ec arena-box)))
         (pack  (atomic-box-ref (.@ ec pack-box)))
         (st    (.@ ec stats))
         (dom   (if (> tenant-domain 0) tenant-domain 1001))
         (ent   (emmu-cache-get-session ec retract-sid)))
    (cond
     ((not ent) `((ok . #f) (status . 404) (error . "session_not_found")))
     ((not (= (.@ ent domain) dom))
      (atomic-fx-vector-add! st 14 1)
      `((ok . #f) (status . 403) (error . "weaver_tenant_mismatch")))
     (else
      (let* ((ep  (atomic-box-update! (.@ ec dred-epoch-box) (lambda (cur) (+ cur 1))))
             (_   (emmu-dred-invalidate-direct! arena (.@ ent slot-idx) ep))
             (_   (atomic-box-set! (.@ ent packed-hsp-box) #f))
             (rok (packstore-dred-retract! pack dom (atomic-box-ref (.@ ent h-spine-box)))))
        (if (= rok 1)
          (let ((sb (atomic-box-take! (.@ ent sb-box)))
                (ps (emmu-cache-pack-stats-alist ec)))
            (when sb (close-spectral-bank! sb))
            (atomic-box-set! (.@ ent heads-box) #f)
            (atomic-box-set! (.@ ent seam-box) #f)
            (atomic-box-set! (.@ ent phase-box) 'retracted)
            (atomic-fx-vector-set! st 12 (cdr (assoc 'generation ps)))
            (atomic-fx-vector-set! st 13 (cdr (assoc 'retracted-entries ps)))
            (%recount-phases! ec)
            `((ok . #t) (status . 200) (retracted-session . ,retract-sid)
              (generation . ,(cdr (assoc 'generation ps)))
              (live-entries . ,(cdr (assoc 'live-entries ps)))
              (retracted-entries . ,(cdr (assoc 'retracted-entries ps)))))
          `((ok . #f) (status . 500) (error . "dred_retract_failed"))))))))

;; Crash-atomic generational PackStore compaction (`generation += 1`, `retracted == 0`).
(def (emmu-cache-compact-pack-now! ec)
  (let* ((pack  (atomic-box-ref (.@ ec pack-box)))
         (st    (.@ ec stats))
         (pstat (make-u64vector 10 0))
         (cok   (if pack (packstore-compact! pack pstat) 0)))
    (if (= cok 1)
      (begin
        (atomic-fx-vector-add! st 11 1)
        (atomic-fx-vector-set! st 12 (u64vector-ref pstat 0))
        (atomic-fx-vector-set! st 13 (u64vector-ref pstat 2))
        `((ok . #t) (status . 200)
          (generation . ,(u64vector-ref pstat 0))
          (live-entries . ,(u64vector-ref pstat 1))
          (retracted-entries . ,(u64vector-ref pstat 2))))
      `((ok . #f) (status . 500) (error . "pack_compact_failed")))))

(def (emmu-cache-telemetry-alist ec)
  (let ((st (.@ ec stats)))
    `((cache-engine           . "emmu-cache")
      (emmu-cache-native-only . ,(atomic-fx-vector-ref st 0))
      (planes-disjoint        . ,(atomic-fx-vector-ref st 1))
      (emmu-publishes         . ,(atomic-fx-vector-ref st 2))
      (emmu-ghost-scans       . ,(atomic-fx-vector-ref st 3))
      (emmu-ghost-hits        . ,(atomic-fx-vector-ref st 4))
      (emmu-forks             . ,(atomic-fx-vector-ref st 5))
      (emmu-parks             . ,(atomic-fx-vector-ref st 6))
      (emmu-recalls           . ,(atomic-fx-vector-ref st 7))
      (pack-dedup-hits        . ,(atomic-fx-vector-ref st 8))
      (pack-dedup-saved-bytes . ,(atomic-fx-vector-ref st 9))
      (pack-restore-syscalls  . ,(atomic-fx-vector-ref st 10))
      (pack-compacts          . ,(atomic-fx-vector-ref st 11))
      (pack-generation        . ,(atomic-fx-vector-ref st 12))
      (pack-retracted-after   . ,(atomic-fx-vector-ref st 13))
      (tenant-rejects         . ,(atomic-fx-vector-ref st 14))
      (active-liquid-scopes   . ,(atomic-fx-vector-ref st 15))
      (parked-symbolic-scopes . ,(atomic-fx-vector-ref st 16)))))

(def (mesh-emmu-cache-contract-admitted?
      native-only planes-disj publishes ghost-hits forks parks recalls
      dedup-hits restore-syscalls compacts pack-gen retracted-after tenant-rejects
      conc-clients distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)
  (let ((v (u32vector native-only planes-disj publishes ghost-hits forks parks recalls
                      dedup-hits restore-syscalls compacts pack-gen retracted-after tenant-rejects
                      conc-clients distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr)))
    (= (c-kont-idwr-unified-8d-emmu-cache-admitted v) 1)))

;; Canonical `:std/interface` adapter for `(emmu-kv +mesh-emmu-cache)`.
(defstruct mesh-emmu-cache-adapter () final: #t)

(defmethod {open-cache! mesh-emmu-cache-adapter}
  (lambda (_self pack-path arena-cap pack-bytes fresh?)
    (open-mesh-emmu-cache! pack-path
                           arena-cap: arena-cap
                           pack-bytes: pack-bytes
                           fresh?: fresh?)))

(defmethod {close-cache! mesh-emmu-cache-adapter}
  (lambda (_self ec) (close-mesh-emmu-cache! ec)))

(defmethod {publish-turn! mesh-emmu-cache-adapter}
  (lambda (_self ec session-id tenant-domain model-id wemb wave hdim prompt-text)
    (emmu-cache-publish-turn! ec session-id tenant-domain model-id wemb wave hdim prompt-text)))

(defmethod {fork-session! mesh-emmu-cache-adapter}
  (lambda (_self ec parent-sid child-sid tenant-domain)
    (emmu-cache-fork-session! ec parent-sid child-sid tenant-domain)))

(defmethod {park-session! mesh-emmu-cache-adapter}
  (lambda (_self ec session-id tenant-domain)
    (emmu-cache-park-session! ec session-id tenant-domain)))

(defmethod {recall-session! mesh-emmu-cache-adapter}
  (lambda (_self ec session-id tenant-domain)
    (emmu-cache-recall-session! ec session-id tenant-domain)))

(defmethod {compact-session! mesh-emmu-cache-adapter}
  (lambda (_self ec retract-sid tenant-domain)
    (emmu-cache-compact-session! ec retract-sid tenant-domain)))

(defmethod {retract-session-only! mesh-emmu-cache-adapter}
  (lambda (_self ec retract-sid tenant-domain)
    (emmu-cache-retract-session-only! ec retract-sid tenant-domain)))

(defmethod {compact-pack-now! mesh-emmu-cache-adapter}
  (lambda (_self ec) (emmu-cache-compact-pack-now! ec)))

(defmethod {rehydrate-symbolic-entry! mesh-emmu-cache-adapter}
  (lambda (_self ec session-id tenant-domain model-id hdim hsp32 parent-sp ghost16)
    (emmu-cache-rehydrate-symbolic-entry!
      ec session-id tenant-domain model-id hdim hsp32 parent-sp ghost16)))

(defmethod {pack-stats-alist mesh-emmu-cache-adapter}
  (lambda (_self ec) (emmu-cache-pack-stats-alist ec)))

(defmethod {get-session mesh-emmu-cache-adapter}
  (lambda (_self ec session-id) (emmu-cache-get-session ec session-id)))

(defmethod {next-dred-epoch! mesh-emmu-cache-adapter}
  (lambda (_self ec) (emmu-cache-next-dred-epoch! ec)))

(defmethod {record-tenant-reject! mesh-emmu-cache-adapter}
  (lambda (_self ec) (emmu-cache-record-tenant-reject! ec)))

(defmethod {telemetry-alist mesh-emmu-cache-adapter}
  (lambda (_self ec) (emmu-cache-telemetry-alist ec)))

(defmethod {contract-admitted? mesh-emmu-cache-adapter}
  (lambda (_self native-only planes-disj publishes ghost-hits forks parks recalls
                 dedup-hits restore-syscalls compacts pack-gen retracted-after
                 tenant-rejects conc-clients distinct-models reloads aux-ram
                 peak-phys peak-mtl darwin-hr)
    (mesh-emmu-cache-contract-admitted?
      native-only planes-disj publishes ghost-hits forks parks recalls
      dedup-hits restore-syscalls compacts pack-gen retracted-after
      tenant-rejects conc-clients distinct-models reloads aux-ram
      peak-phys peak-mtl darwin-hr)))

(def (make-mesh-emmu-cache-iface)
  (MeshEmmuCacheIface (make-mesh-emmu-cache-adapter)))
