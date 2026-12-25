;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified EMMU Tier-3 Pack-Store & Session Coordinator
;;; (`runtime/emmu-kv/features/epistemic-mmu/coordinator.ss`):
;;;   - Typed concurrent wrappers for `kont_emmu_pack_*` single-mmap content-addressed
;;;     Pack-Store (zero per-restore syscalls, tenant-scoped exact blob dedup,
;;;     DRed retraction, crash-atomic generational compaction).
;;;   - Unified `emmu-coordinator` composing:
;;;       1. Canonical 6-field frame admission
;;;       2. Anti-Trap firewall quarantine guard
;;;       3. Universal `EmmuBasePolicy.` profile projection
;;;       4. Tier-1 Plane-A lock-free lookup + ARM64 NEON Ghost scan
;;;       5. Tier-3 Pack-Store zero-syscall restore & deduplicated checkpoint
;;;       6. Columnar `Super32` NEON exact attention pruning

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/std/algorithms/content-packstore
        "./arena.ss"
        "./policy.ss"
        "./frame.ss")

(export (struct-out emmu-packstore)
        (struct-out emmu-pack-stats)
        emmu-pack-open
        emmu-pack-close!
        emmu-pack-closed?
        emmu-pack-put!
        emmu-pack-restore!
        emmu-pack-dred-retract!
        emmu-pack-compact!
        emmu-pack-get-stats
        (struct-out emmu-coordinator)
        (struct-out emmu-coord-receipt)
        emmu-coordinator-create
        emmu-coordinator-create-for-profile
        emmu-coordinator-close!
        emmu-coordinator-closed?
        emmu-coordinator-admit-and-checkpoint!
        emmu-coordinator-restore-and-prune)

;; --- Tier-3 Unified Single-mmap Pack-Store ---

(defstruct emmu-packstore
  ((ptr        : :t)
   (path       : :string)
   (closed-b   : :t)   ;; atomic-fxbox: 0=open, 1=closed exact-once
   (inflight-b : :t)   ;; atomic-fxbox: active native borrows
   (drain-comp : Completion))
  transparent: #t
  final: #t)

(defrules %with-pack-inflight ()
  ((_ ps fail-val body ...)
   (let ((__ps ps))
     (atomic-fxbox-fetch-add! (emmu-packstore-inflight-b __ps) 1 (memory-order acquire-release))
     (unwind-protect
       (if (emmu-pack-closed? __ps)
         fail-val
         (begin body ...))
       (let ((prev (atomic-fxbox-fetch-add! (emmu-packstore-inflight-b __ps) -1 (memory-order acquire-release))))
         (when (and (fx= prev 1)
                    (not (fx= (atomic-fxbox-ref (emmu-packstore-closed-b __ps) (memory-order acquire)) 0)))
           (completion-try-post! (emmu-packstore-drain-comp __ps) #t)))))))

(defstruct emmu-pack-stats
  ((generation        : :fixnum)
   (live-entries      : :fixnum)
   (retracted-entries : :fixnum)
   (dedup-hits        : :fixnum)
   (unique-blobs      : :fixnum)
   (restore-syscalls  : :fixnum)
   (dedup-saved-bytes : :fixnum)
   (unique-bytes      : :fixnum)
   (arena-used-bytes  : :fixnum)
   (total-file-bytes  : :fixnum))
  transparent: #t
  final: #t)

(def (%decode-pack-stats (v : :u64vector))
  (make-emmu-pack-stats
   (u64vector-ref v 0) (u64vector-ref v 1) (u64vector-ref v 2)
   (u64vector-ref v 3) (u64vector-ref v 4) (u64vector-ref v 5)
   (u64vector-ref v 6) (u64vector-ref v 7) (u64vector-ref v 8)
   (u64vector-ref v 9)))

(def (emmu-pack-open (path : :string) (dir-cap : :fixnum)
                     (blob-cap : :fixnum) (arena-cap-bytes : :fixnum))
  (let ((p (packstore-open path dir-cap blob-cap arena-cap-bytes)))
    (unless p (error "emmu-pack-open failed" path dir-cap blob-cap arena-cap-bytes))
    (make-emmu-packstore p path (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-completion 'emmu-pack-drain))))

(def (emmu-pack-closed? (ps : emmu-packstore)) => :boolean
  (or (not (fx= (atomic-fxbox-ref (emmu-packstore-closed-b ps) (memory-order acquire)) 0))
      (not (emmu-packstore-ptr ps))))

;; Exact-once event-driven close draining all active inflight borrows via `:std/sync/completion`.
(def (emmu-pack-close! (ps : emmu-packstore)) => :boolean
  (if (fx= (atomic-fxbox-swap! (emmu-packstore-closed-b ps) 1 (memory-order acquire-release)) 0)
    (begin
      (when (fx= (atomic-fxbox-ref (emmu-packstore-inflight-b ps) (memory-order acquire)) 0)
        (completion-try-post! (emmu-packstore-drain-comp ps) #t))
      (completion-wait! (emmu-packstore-drain-comp ps))
      (when (emmu-packstore-ptr ps)
        (packstore-close! (emmu-packstore-ptr ps))
        (emmu-packstore-ptr-set! ps #f))
      #t)
    #f))

(def (emmu-pack-put! (ps : emmu-packstore) (domain : :fixnum)
                     (h-spine : :u8vector) (parent-h-spine : :t)
                     (ghost-sig : :u8vector) (head-tiers : :u8vector)
                     (heads-f32 : :f32vector) (n-heads : :fixnum)
                     (head-elems : :fixnum) (conv1d-seam : :f32vector))
  (%with-pack-inflight ps #f
    (let ((out10 (make-u64vector 10 0))
          (psp   (if (u8vector? parent-h-spine) parent-h-spine (make-u8vector 0))))
      (if (= 1 (packstore-put!
                (emmu-packstore-ptr ps) domain h-spine psp ghost-sig
                head-tiers heads-f32 n-heads head-elems
                conv1d-seam (f32vector-length conv1d-seam) out10))
        (%decode-pack-stats out10)
        #f))))

(def (emmu-pack-restore! (ps : emmu-packstore) (req-domain : :fixnum)
                         (req-h-spine : :u8vector) (req-parent-h-spine : :t)
                         (parent-heads-f32 : :t) (out-heads-f32 : :f32vector)
                         (n-heads : :fixnum) (head-elems : :fixnum)
                         (out-seam-f32 : :f32vector))
  (%with-pack-inflight ps #f
    (let ((out10 (make-u64vector 10 0))
          (psp   (if (u8vector? req-parent-h-spine) req-parent-h-spine (make-u8vector 0)))
          (ph    (if (f32vector? parent-heads-f32) parent-heads-f32 (make-f32vector 0))))
      (if (= 1 (packstore-restore!
                (emmu-packstore-ptr ps) req-domain req-h-spine psp ph
                out-heads-f32 n-heads head-elems
                out-seam-f32 (f32vector-length out-seam-f32) out10))
        (%decode-pack-stats out10)
        #f))))

(def (emmu-pack-dred-retract! (ps : emmu-packstore) (req-domain : :fixnum)
                              (h-spine : :u8vector))
  (%with-pack-inflight ps #f
    (= 1 (packstore-dred-retract! (emmu-packstore-ptr ps) req-domain h-spine))))

(def (emmu-pack-compact! (ps : emmu-packstore))
  (%with-pack-inflight ps #f
    (let ((out10 (make-u64vector 10 0)))
      (if (= 1 (packstore-compact! (emmu-packstore-ptr ps) out10))
        (%decode-pack-stats out10)
        #f))))

(def (emmu-pack-get-stats (ps : emmu-packstore))
  (%with-pack-inflight ps #f
    (let ((out10 (make-u64vector 10 0)))
      (if (= 1 (packstore-stats! (emmu-packstore-ptr ps) out10))
        (%decode-pack-stats out10)
        #f))))

;; --- Unified EMMU Session Coordinator ---

(defstruct emmu-coordinator
  ((arena      : :t)                 ; Tier-1 Dual-Plane 64 B SoA arena
   (packstore  : emmu-packstore)     ; Tier-3 single-mmap content-addressed Pack-Store
   (super32    : emmu-super32-slab)  ; Columnar Super32 exact attention pruner
   (policy     : emmu-model-policy)  ; Universal POO model policy
   (closed-b   : :t)                 ; atomic-fxbox: 0=open, 1=closed exact-once
   (inflight-b : :t)                 ; atomic-fxbox: active coordinator borrows
   (drain-comp : Completion))
  transparent: #t
  final: #t)

(defrules %with-coord-inflight ()
  ((_ coord fail-val body ...)
   (let ((__c coord))
     (atomic-fxbox-fetch-add! (emmu-coordinator-inflight-b __c) 1 (memory-order acquire-release))
     (unwind-protect
       (if (emmu-coordinator-closed? __c)
         fail-val
         (begin body ...))
       (let ((prev (atomic-fxbox-fetch-add! (emmu-coordinator-inflight-b __c) -1 (memory-order acquire-release))))
         (when (and (fx= prev 1)
                    (not (fx= (atomic-fxbox-ref (emmu-coordinator-closed-b __c) (memory-order acquire)) 0)))
           (completion-try-post! (emmu-coordinator-drain-comp __c) #t)))))))

(defstruct emmu-coord-receipt
  ((admitted?         : :boolean)
   (reason            : :symbol)
   (tier1-slot        : :fixnum)
   (tier1-epoch       : :fixnum)
   (pack-stats        : :t)
   (prune-stats       : :t)
   (kept-block-indices : :t)
   (verified-work-us  : :fixnum))
  transparent: #t
  final: #t)

(def (emmu-coordinator-create (model-profile : :t)
                              (arena-slots : :fixnum)
                              (pack-path : :string)
                              (pack-dir-cap : :fixnum)
                              (pack-blob-cap : :fixnum)
                              (pack-arena-bytes : :fixnum)
                              (s32-blocks : :fixnum)
                              (s32-head-dim : :fixnum))
  (let* ((pol   (emmu-project-model-policy model-profile))
         (arena (emmu-arena-create arena-slots))
         (ps    (emmu-pack-open pack-path pack-dir-cap pack-blob-cap pack-arena-bytes))
         (s32   (emmu-super32-create s32-blocks s32-head-dim)))
    (make-emmu-coordinator arena ps s32 pol (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-completion 'emmu-coord-drain))))

;; Pure POO profile-driven constructor: derives Super32 head-dim and retention
;; policy automatically from `model-profile` + optional `policy-override` child prototype.
(def (emmu-coordinator-create-for-profile (model-profile : :t)
                                          (arena-slots : :fixnum)
                                          (pack-path : :string)
                                          (pack-dir-cap : :fixnum)
                                          (pack-blob-cap : :fixnum)
                                          (pack-arena-bytes : :fixnum)
                                          (s32-blocks : :fixnum)
                                          (policy-override #f))
  (let* ((pol   (emmu-project-model-policy model-profile policy-override))
         (dim   (emmu-model-policy-super32-head-dim pol))
         (arena (emmu-arena-create arena-slots))
         (ps    (emmu-pack-open pack-path pack-dir-cap pack-blob-cap pack-arena-bytes))
         (s32   (emmu-super32-create s32-blocks dim)))
    (make-emmu-coordinator arena ps s32 pol (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-completion 'emmu-coord-drain))))

(def (emmu-coordinator-closed? (coord : emmu-coordinator)) => :boolean
  (not (fx= (atomic-fxbox-ref (emmu-coordinator-closed-b coord) (memory-order acquire)) 0)))

;; Exact-once event-driven coordinator close draining inflight ops via `:std/sync/completion`.
(def (emmu-coordinator-close! (coord : emmu-coordinator)) => :boolean
  (if (fx= (atomic-fxbox-swap! (emmu-coordinator-closed-b coord) 1 (memory-order acquire-release)) 0)
    (begin
      (when (fx= (atomic-fxbox-ref (emmu-coordinator-inflight-b coord) (memory-order acquire)) 0)
        (completion-try-post! (emmu-coordinator-drain-comp coord) #t))
      (completion-wait! (emmu-coordinator-drain-comp coord))
      (emmu-super32-close! (emmu-coordinator-super32 coord))
      (emmu-pack-close! (emmu-coordinator-packstore coord))
      (emmu-arena-close! (emmu-coordinator-arena coord))
      #t)
    #f))

(def (%reject-receipt (reason : :symbol))
  (make-emmu-coord-receipt #f reason -1 0 #f #f #f 0))

(def (emmu-coordinator-admit-and-checkpoint!
      (coord : emmu-coordinator)
      (frame : emmu-interop-frame)
      (slot-idx : :fixnum)
      (ghost-sig : :u8vector)
      (parent-h-spine : :t)
      (head-tiers : :u8vector)
      (heads-f32 : :f32vector)
      (n-heads : :fixnum)
      (head-elems : :fixnum)
      (conv1d-seam : :f32vector)
      (token-len : :fixnum)
      (max-rho-q16 : :fixnum))
  (%with-coord-inflight coord (%reject-receipt 'coordinator-closed)
    (cond
     ((not (emmu-frame-valid? frame))
      (%reject-receipt 'invalid-frame))
     ((emmu-quarantined? (emmu-coordinator-arena coord))
      (%reject-receipt 'firewall-quarantined))
     (else
      (let* ((dom   (emmu-interop-frame-weaver-domain-tag frame))
             (sp    (emmu-interop-frame-h-spine frame))
             (role  (emmu-interop-frame-role frame))
             (wus   (emmu-interop-frame-verified-work-us frame))
             (pstat (emmu-pack-put! (emmu-coordinator-packstore coord)
                                    dom sp parent-h-spine ghost-sig
                                    head-tiers heads-f32 n-heads head-elems
                                    conv1d-seam)))
        (if (not pstat)
          (%reject-receipt 'packstore-put-rejected)
          (let ((epoch (emmu-publish! (emmu-coordinator-arena coord)
                                      slot-idx sp ghost-sig dom
                                      token-len max-rho-q16 role
                                      slot-idx (emmu-pack-stats-generation pstat))))
            (if (= epoch 0)
              ;; Compensating Tier-3 DRed retraction eliminates split-brain orphan blobs.
              (begin
                (emmu-pack-dred-retract! (emmu-coordinator-packstore coord) dom sp)
                (%reject-receipt 'tier1-publish-rejected))
              (make-emmu-coord-receipt #t 'checkpoint-admitted
                                       slot-idx epoch pstat #f #f wus)))))))))

(def (emmu-coordinator-restore-and-prune
      (coord : emmu-coordinator)
      (frame : emmu-interop-frame)
      (parent-h-spine : :t)
      (parent-heads-f32 : :t)
      (out-heads-f32 : :f32vector)
      (n-heads : :fixnum)
      (head-elems : :fixnum)
      (out-seam-f32 : :f32vector)
      (query-f32 : :f32vector)
      (n-s32-blocks : :fixnum)
      (n-sink : :fixnum)
      (n-local : :fixnum)
      (prune-threshold : :flonum))
  (%with-coord-inflight coord (%reject-receipt 'coordinator-closed)
    (cond
     ((not (emmu-frame-valid? frame))
      (%reject-receipt 'invalid-frame))
     ((emmu-quarantined? (emmu-coordinator-arena coord))
      (%reject-receipt 'firewall-quarantined))
     (else
      (let* ((dom   (emmu-interop-frame-weaver-domain-tag frame))
             (sp    (emmu-interop-frame-h-spine frame))
             (wus   (emmu-interop-frame-verified-work-us frame))
             (pstat (emmu-pack-restore! (emmu-coordinator-packstore coord)
                                        dom sp parent-h-spine parent-heads-f32
                                        out-heads-f32 n-heads head-elems out-seam-f32)))
        (if (not pstat)
          (%reject-receipt 'packstore-restore-rejected)
          (let-values (((kept-idx s32-stat)
                        (emmu-super32-prune-neon (emmu-coordinator-super32 coord)
                                                 query-f32 n-s32-blocks dom
                                                 n-sink n-local prune-threshold)))
            (make-emmu-coord-receipt #t 'restored-and-pruned
                                     -1 0 pstat s32-stat kept-idx wus))))))))
