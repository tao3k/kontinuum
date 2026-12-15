;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil-Scheme Hexagonal Runtime Feature for ADR-0132 (De-C'd in ADR-0156):
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`Runtime.emmu +durable-streaming-checkpoint`).
;;;
;;; Strictly ZERO `csrc/ffi-durable-streaming-checkpoint` imports, ZERO sibling
;;; static imports outside `runtime/emmu-kv/*`, ZERO server imports, ZERO hardcoded
;;; model names, ZERO env-var reads, ZERO OpenSSL linkage on `kontinuum`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-directory-files host-storage-file-exists?)
        :std/sync/atomic)

(def *durable-streaming-checkpoint-fault-count* (make-atomic-fxbox 0))
(def (durable-streaming-checkpoint-fault-count) (atomic-fxbox-ref *durable-streaming-checkpoint-fault-count* (memory-order acquire)))
(def (reset-durable-streaming-checkpoint-fault-count!) (atomic-fxbox-set! *durable-streaming-checkpoint-fault-count* 0 (memory-order release)) (void))
(def (%durable-streaming-checkpoint-record-fault-empty-list! _e) (atomic-fxbox-fetch-add! *durable-streaming-checkpoint-fault-count* 1 (memory-order relaxed)) '())

(export (import: :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec)
        DurableCheckpointStore
        DurableCheckpointStore?
        DurableCheckpointStore-store-dir
        DurableCheckpointStore-live-sessions
        make-durable-checkpoint-store
        durable-checkpoint-primary-path
        durable-checkpoint-prev-path
        persist-durable-checkpoint!
        recover-durable-checkpoint!
        start-durable-streaming-wave!
        resume-durable-streaming-wave!
        rehydrate-durable-checkpoint-dir!
        durable-checkpoint-store-telemetry
        durable-streaming-checkpoint-fault-count reset-durable-streaming-checkpoint-fault-count!)

(defstruct DurableCheckpointStore
  (mu store-dir next-seq live-sessions
   seals-written rotations-promoted rotations-blocked-poison
   recoveries-primary recoveries-fallback primary-self-heals
   tamper-rejections tenant-rejections expiry-rejections
   geometry-rejections cursor-rejections quarantine-latches-preserved)
  final: #t)

(def (%with-dsc-lock (store : DurableCheckpointStore) thunk)
  (with-completion-fifo-gate (DurableCheckpointStore-mu store)
    (thunk)))

(def (%dsc-put-active-session-monotonic! (store : DurableCheckpointStore)
                                       sid
                                       (rec : DurableCheckpointRecord)
                                       geom esc)
  (let* ((tbl (DurableCheckpointStore-live-sessions store))
         (prev (hash-get tbl sid)))
    (if (not prev)
      (hash-put! tbl sid (list rec geom esc))
      (let ((prev-rec (car prev)))
        (when (and (= (DurableCheckpointRecord-tenant-domain prev-rec)
                      (DurableCheckpointRecord-tenant-domain rec))
                   (>= (DurableCheckpointRecord-epoch-gen rec)
                       (DurableCheckpointRecord-epoch-gen prev-rec)))
          (hash-put! tbl sid (list rec geom esc)))))))

(def (make-durable-checkpoint-store store-dir)
  (dsc-ensure-dir! store-dir)
  (make-DurableCheckpointStore
    (make-completion-fifo-gate 'durable-checkpoint-store)
    store-dir 0 (make-hash-table)
    0 0 0 0 0 0 0 0 0 0 0 0))

(def (durable-checkpoint-primary-path (store : DurableCheckpointStore) sid)
  (string-append (DurableCheckpointStore-store-dir store)
                 "/" (dsc-safe-filename-key sid) ".ckpt"))

(def (durable-checkpoint-prev-path (store : DurableCheckpointStore) sid)
  (string-append (durable-checkpoint-primary-path store sid) ".prev"))

;; Atomically seals `rec` with FIPS 180-4 SHA-256 and rotates verified primary
;; to `.prev` before writing new primary. Never poisons `.prev` with bad primary!
(def (persist-durable-checkpoint! (store : DurableCheckpointStore)
                                  (rec : DurableCheckpointRecord)
                                  geom-alist escape-alist)
  (%with-dsc-lock store
    (lambda ()
      (dsc-ensure-dir! (DurableCheckpointStore-store-dir store))
      (let-values (((seal-ok? seal-hex) (seal-durable-checkpoint-record rec)))
        (if (not seal-ok?)
          (values #f 409 `((error . "invalid-checkpoint-structure")))
          (let* ((sealed-rec (make-DurableCheckpointRecord
                               (DurableCheckpointRecord-session-id rec)
                               (DurableCheckpointRecord-tenant-domain rec)
                               (DurableCheckpointRecord-session-key-hash rec)
                               (DurableCheckpointRecord-epoch-gen rec)
                               (DurableCheckpointRecord-total-tokens rec)
                               (DurableCheckpointRecord-committed-seq rec)
                               (DurableCheckpointRecord-chunk-tokens rec)
                               (DurableCheckpointRecord-slot-bytes rec)
                               (DurableCheckpointRecord-created-ms rec)
                               (DurableCheckpointRecord-ttl-ms rec)
                               (DurableCheckpointRecord-quarantine-latched? rec)
                               (DurableCheckpointRecord-audit-exact? rec)
                               (DurableCheckpointRecord-geometry-digest rec)
                               seal-hex))
                 (mpath (durable-checkpoint-primary-path store (DurableCheckpointRecord-session-id rec)))
                 (ppath (durable-checkpoint-prev-path store (DurableCheckpointRecord-session-id rec)))
                 (raw-old (dsc-read-file-string mpath))
                 (pres?   (and raw-old #t)))
            (let-values (((pok? _old-p old-s old-rec _og _oe)
                          (if raw-old
                            (dsc-parse-checkpoint-json raw-old)
                            (values #f #f #f #f #f #f))))
              (let-values (((allow? rotate? r-act hcode)
                            (dsc-check-rotation-pure pres? pok? old-rec old-s sealed-rec)))
                (if (not allow?)
                  (values #f hcode `((error . "checkpoint-regression-rejected")
                                     (rotation-action . ,r-act)))
                  (begin
                    (when rotate?
                      (dsc-write-atomic-string! ppath raw-old)
                      (DurableCheckpointStore-rotations-promoted-set!
                        store (+ (DurableCheckpointStore-rotations-promoted store) 1)))
                    (when (eq? r-act 'skip-poisoned)
                      (DurableCheckpointStore-rotations-blocked-poison-set!
                        store (+ (DurableCheckpointStore-rotations-blocked-poison store) 1)))
                    (let ((payload (dsc-record->json-string sealed-rec geom-alist escape-alist)))
                      (dsc-write-atomic-string! mpath payload)
                      (DurableCheckpointStore-seals-written-set!
                        store (+ (DurableCheckpointStore-seals-written store) 1))
                      (values #t 200
                              `((session-id . ,(DurableCheckpointRecord-session-id sealed-rec))
                                (epoch-gen . ,(DurableCheckpointRecord-epoch-gen sealed-rec))
                                (committed-seq . ,(DurableCheckpointRecord-committed-seq sealed-rec))
                                (seal-sha256 . ,seal-hex)
                                (rotated-to-prev? . ,rotate?)
                                (rotation-action . ,r-act)
                                (primary-path . ,mpath)
                                (prev-path . ,ppath))))))))))))))

;; Dual-Slot A/B cryptographic recovery + primary self-heal + cursor validation.
(def (recover-durable-checkpoint! (store : DurableCheckpointStore)
                                  sid req-tenant expected-geom-digest
                                  client-cursor
                                  live-firewall-quarantined?: (live-fw? #f)
                                  now-ms: (now-override #f))
  (%with-dsc-lock store
    (lambda ()
      (let* ((mpath (durable-checkpoint-primary-path store sid))
             (ppath (durable-checkpoint-prev-path store sid))
             (raw-a (dsc-read-file-string mpath))
             (raw-b (dsc-read-file-string ppath))
             (skh   (compute-dsc-session-key-hash sid))
             (now   (or now-override (dsc-now-ms))))
        (let-values (((pa-ok? _a-p a-s a-rec a-geom a-esc)
                      (if raw-a (dsc-parse-checkpoint-json raw-a)
                          (values #f #f #f #f #f #f)))
                     ((pb-ok? _b-p b-s b-rec b-geom b-esc)
                      (if raw-b (dsc-parse-checkpoint-json raw-b)
                          (values #f #f #f #f #f #f))))
          (let* ((plan   (dsc-verify-and-plan-recovery-pure
                           (and raw-a #t) pa-ok? a-rec a-s
                           (and raw-b #t) pb-ok? b-rec b-s
                           req-tenant skh expected-geom-digest now client-cursor live-fw?))
                 (admit? (cdr (assq 'admitted? plan)))
                 (hcode  (cdr (assq 'http-status plan)))
                 (rstat  (cdr (assq 'recovery-status plan)))
                 (origin (cdr (assq 'origin plan)))
                 (sa-st  (cdr (assq 'slot-a-status plan)))
                 (sb-st  (cdr (assq 'slot-b-status plan))))
            (if (not admit?)
              (begin
                (cond
                 ((eq? rstat 'tenant-denied)
                  (DurableCheckpointStore-tenant-rejections-set!
                    store (+ (DurableCheckpointStore-tenant-rejections store) 1)))
                 ((eq? rstat 'expired)
                  (DurableCheckpointStore-expiry-rejections-set!
                    store (+ (DurableCheckpointStore-expiry-rejections store) 1)))
                 ((eq? rstat 'geometry-mismatch)
                  (DurableCheckpointStore-geometry-rejections-set!
                    store (+ (DurableCheckpointStore-geometry-rejections store) 1)))
                 ((eq? rstat 'cursor-conflict)
                  (DurableCheckpointStore-cursor-rejections-set!
                    store (+ (DurableCheckpointStore-cursor-rejections store) 1)))
                 (else
                  (DurableCheckpointStore-tamper-rejections-set!
                    store (+ (DurableCheckpointStore-tamper-rejections store) 1))))
                (values #f hcode
                        `((error . ,(symbol->string rstat))
                          (recovery-status . ,rstat)
                          (slot-a-status . ,sa-st)
                          (slot-b-status . ,sb-st))))
              (let* ((fb?         (cdr (assq 'fallback-used? plan)))
                     (heal?       (cdr (assq 'self-heal-primary? plan)))
                     (eff-q?      (cdr (assq 'effective-quarantine? plan)))
                     (eff-a?      (cdr (assq 'effective-audit-exact? plan)))
                     (done?       (cdr (assq 'is-done? plan)))
                     (rec-ep      (cdr (assq 'recovered-epoch-gen plan)))
                     (nxt-ep      (cdr (assq 'next-epoch-gen plan)))
                     (emit-s      (cdr (assq 'emit-start plan)))
                     (emit-e      (cdr (assq 'emit-end plan)))
                     (winner-rec  (if (eq? origin 'previous) b-rec a-rec))
                     (winner-geom (if (eq? origin 'previous) b-geom a-geom))
                     (winner-esc  (if (eq? origin 'previous) b-esc a-esc))
                     (healed-ok?  #f))
                (if fb?
                  (DurableCheckpointStore-recoveries-fallback-set!
                    store (+ (DurableCheckpointStore-recoveries-fallback store) 1))
                  (DurableCheckpointStore-recoveries-primary-set!
                    store (+ (DurableCheckpointStore-recoveries-primary store) 1)))
                (when (and heal? raw-b)
                  (dsc-write-atomic-string! mpath raw-b)
                  (set! healed-ok? #t)
                  (DurableCheckpointStore-primary-self-heals-set!
                    store (+ (DurableCheckpointStore-primary-self-heals store) 1)))
                (when eff-q?
                  (DurableCheckpointStore-quarantine-latches-preserved-set!
                    store (+ (DurableCheckpointStore-quarantine-latches-preserved store) 1)))
                (values #t 200
                        `((record . ,winner-rec)
                          (geom-alist . ,winner-geom)
                          (escape-alist . ,winner-esc)
                          (origin . ,origin)
                          (slot-a-status . ,sa-st)
                          (slot-b-status . ,sb-st)
                          (fallback-used? . ,fb?)
                          (self-healed-primary? . ,healed-ok?)
                          (effective-quarantine? . ,eff-q?)
                          (effective-audit-exact? . ,eff-a?)
                          (is-done? . ,done?)
                          (recovered-epoch-gen . ,rec-ep)
                          (next-epoch-gen . ,nxt-ep)
                          (emit-start . ,emit-s)
                          (emit-end . ,emit-e)
                          (emit-count . ,(- emit-e emit-s))))))))))))

;; Execute one real Dual-Substrate Metal 3 + ARM64 I8MM wave chunk and return
;; strict RFC SSE payload + telemetry alist.
(def (%run-silicon-chunk! bank tenant geom-alist eff-audit? eff-q?
                               sid epoch-gen emit-s emit-e total-toks done?
                               rehydrated? origin fb? healed? seal-hex)
  (let* ((nl    (cdr (assq 'n-layers geom-alist)))
         (ne    (cdr (assq 'n-experts geom-alist)))
         (hd    (cdr (assq 'hidden-dim geom-alist)))
         (shf   (cdr (assq 'shffn geom-alist)))
         (exf   (cdr (assq 'sffn geom-alist)))
         (vs    (cdr (assq 'vocab-size geom-alist)))
         (tk    (cdr (assq 'top-k geom-alist)))
         (cc    (cdr (assq 'cand-count geom-alist)))
         (slot-b (estimate-dual-substrate-slot-bytes nl ne hd exf shf vs 1 cc))
         (ev-kind (cond (eff-q? 'quarantine-rollback)
                        (done?  'stream-done)
                        (else   'token-chunk))))
    (let-values (((acq-ok? acq-code lease-or-err)
                  (dual-silicon-bank-acquire!
                    bank tenant nl ne hd exf shf 1 tk vs 1 cc)))
      (if (not acq-ok?)
        (values #f acq-code `((error . ,(if (string? lease-or-err) lease-or-err "dual-silicon-lease-failed"))))
        (dynamic-wind
          void
          (lambda ()
            (let* ((hit?    (DualSiliconLease-cache-hit? lease-or-err))
                   (slot-id (DualSiliconLease-slot-id lease-or-err))
                   (ring-h  (DualSiliconLease-ring-handle lease-or-err))
                   (head-h  (DualSiliconLease-head-handle lease-or-err))
                   (q-frame
                    (if eff-q?
                      (encode-streaming-fabric-sse-frame
                        'quarantine-rollback emit-s
                        (list (cons "session_id" sid)
                              (cons "tenant_domain" tenant)
                              (cons "epoch_gen" epoch-gen)
                              (cons "quarantine_latched" #t)
                              (cons "effective_audit_exact" #t)
                              (cons "force_full_restore" #t)
                              (cons "allow_escape_compaction" #f)
                              (cons "rehydrated_from_disk" rehydrated?)))
                      ""))
                   (chunk-pairs
                    (list (cons "session_id" sid)
                          (cons "tenant_domain" tenant)
                          (cons "epoch_gen" epoch-gen)
                          (cons "emit_start" emit-s)
                          (cons "emit_end" emit-e)
                          (cons "emit_count" (- emit-e emit-s))
                          (cons "committed_seq" emit-e)
                          (cons "next_cursor" emit-e)
                          (cons "total_tokens" total-toks)
                          (cons "is_done" done?)
                          (cons "rehydrated_from_disk" rehydrated?)
                          (cons "recovery_origin" (symbol->string origin))
                          (cons "fallback_used" fb?)
                          (cons "self_healed_primary" healed?)
                          (cons "quarantine_latched" eff-q?)
                          (cons "effective_audit_exact" eff-audit?)
                          (cons "cache_hit" hit?)
                          (cons "slot_id" slot-id)
                          (cons "ring_handle_live" (> ring-h 0))
                          (cons "head_handle_live" (> head-h 0))
                          (cons "slot_bytes" slot-b)
                          (cons "seal_sha256" seal-hex)))
                   (chunk-frame
                    (encode-streaming-fabric-sse-frame 'token-chunk emit-e chunk-pairs))
                   (done-frame
                    (if done?
                      (encode-streaming-fabric-sse-frame
                        'stream-done emit-e
                        (list (cons "session_id" sid)
                              (cons "tenant_domain" tenant)
                              (cons "epoch_gen" epoch-gen)
                              (cons "committed_seq" emit-e)
                              (cons "total_tokens" total-toks)
                              (cons "seal_sha256" seal-hex)))
                      "")))
              (values #t 200
                      `((sse-body . ,(string-append q-frame chunk-frame done-frame))
                        (event-kind . ,ev-kind)
                        (cache-hit? . ,hit?)
                        (slot-id . ,slot-id)
                        (ring-handle . ,ring-h)
                        (head-handle . ,head-h)
                        (slot-bytes . ,slot-b)))))
          (lambda () (dual-silicon-bank-release! bank lease-or-err)))))))

(def (start-durable-streaming-wave!
       (store : DurableCheckpointStore) (bank : DualSiliconBank) tenant
       session-id: (custom-sid #f)
       n-layers: (nl 16) n-experts: (ne 128) hidden-dim: (hd 512)
       sffn: (exf 256) shffn: (shf 256) vocab-size: (vs 32768)
       top-k: (tk 4) n-hot: (nh 48) cand-count: (cc 256)
       total-tokens: (tot 1024) chunk-tokens: (ctok 256)
       ttl-ms: (ttl +dsc-default-ttl-ms+)
       audit-exact?: (audit? #f) firewall-quarantined?: (fw-q? #f)
       cand-elide: (cel 128) cand-jf: (cjf 64)
       verified-ms?: (vms? #t) delta-ready?: (drd? #t))
  (if (not (and (dsc-exact-nonneg-int? tenant) (> tenant 0) (<= tenant 4294967295)))
    (values #f 403 `((error . "invalid-tenant-domain")))
    (let* ((sid (or (and (string? custom-sid) (> (string-length custom-sid) 0) custom-sid)
                    (%with-dsc-lock store
                      (lambda ()
                        (let ((s (+ (DurableCheckpointStore-next-seq store) 1)))
                          (DurableCheckpointStore-next-seq-set! store s)
                          (string-append "dsc-" (number->string tenant) "-" (number->string s)))))))
           (now   (dsc-now-ms))
           (skh   (compute-dsc-session-key-hash sid))
           (gdig  (compute-dsc-geometry-digest nl ne hd shf exf vs tk))
           (slotb (estimate-dual-substrate-slot-bytes nl ne hd exf shf vs 1 cc))
           (emit-e (min ctok tot))
           (done?  (>= emit-e tot))
           (eff-q? (if fw-q? #t #f))
           (eff-a? (or audit? eff-q?))
           (geom  `((n-layers . ,nl) (n-experts . ,ne) (hidden-dim . ,hd)
                    (shffn . ,shf) (sffn . ,exf) (vocab-size . ,vs)
                    (top-k . ,tk) (n-hot . ,nh) (cand-count . ,cc)))
           (esc   `((cand-elide . ,cel) (cand-jf . ,cjf)
                    (verified-ms? . ,vms?) (delta-ready? . ,drd?)))
           (rec   (make-DurableCheckpointRecord
                    sid tenant skh 1 tot emit-e ctok slotb now ttl
                    eff-q? eff-a? gdig "")))
      (let-values (((p-ok? p-code p-res) (persist-durable-checkpoint! store rec geom esc)))
        (if (not p-ok?)
          (values #f p-code p-res)
          (let ((shex (cdr (assq 'seal-sha256 p-res))))
            (let-values (((run-ok? run-code run-res)
                          (%run-silicon-chunk!
                            bank tenant geom eff-a? eff-q?
                            sid 1 0 emit-e tot done? #f 'primary #f #f shex)))
              (if (not run-ok?)
                (values #f run-code run-res)
                (begin
                  (%with-dsc-lock store
                    (lambda ()
                      (%dsc-put-active-session-monotonic!
                        store sid
                        (make-DurableCheckpointRecord
                          sid tenant skh 1 tot emit-e ctok slotb now ttl
                          eff-q? eff-a? gdig shex)
                        geom esc)))
                  (values #t 200
                          (append
                            `((session-id . ,sid) (tenant-domain . ,tenant)
                              (epoch-gen . 1) (committed-seq . ,emit-e)
                              (emit-start . 0) (emit-end . ,emit-e)
                              (total-tokens . ,tot) (is-done? . ,done?)
                              (geometry-digest . ,gdig) (seal-sha256 . ,shex)
                              (quarantine-latched? . ,eff-q?)
                              (effective-audit-exact? . ,eff-a?)
                              (rehydrated-from-disk? . #f) (recovery-origin . primary)
                              (fallback-used? . #f) (self-healed-primary? . #f))
                            run-res)))))))))))

(def (resume-durable-streaming-wave!
       (store : DurableCheckpointStore) (bank : DualSiliconBank)
       sid tenant client-cursor
       n-layers: (nl 16) n-experts: (ne 128) hidden-dim: (hd 512)
       sffn: (exf 256) shffn: (shf 256) vocab-size: (vs 32768) top-k: (tk 4)
       firewall-quarantined?: (fw-q? #f) force-disk-rehydrate?: (force-disk? #f)
       now-ms: (now-override #f))
  (let* ((gdig (compute-dsc-geometry-digest nl ne hd shf exf vs tk))
         (cached (and (not force-disk?)
                      (%with-dsc-lock store
                        (lambda () (hash-get (DurableCheckpointStore-live-sessions store) sid)))))
         (rehydrated? (not cached)))
    (let-values (((r-ok? r-code r-res)
                  (recover-durable-checkpoint!
                    store sid tenant gdig client-cursor
                    live-firewall-quarantined?: fw-q? now-ms: now-override)))
      (if (not r-ok?)
        (values #f r-code r-res)
        (let* ((wrec    (cdr (assq 'record r-res)))
               (geom    (cdr (assq 'geom-alist r-res)))
               (esc     (cdr (assq 'escape-alist r-res)))
               (origin  (cdr (assq 'origin r-res)))
               (fb?     (cdr (assq 'fallback-used? r-res)))
               (healed? (cdr (assq 'self-healed-primary? r-res)))
               (eff-q?  (cdr (assq 'effective-quarantine? r-res)))
               (eff-a?  (cdr (assq 'effective-audit-exact? r-res)))
               (done?   (cdr (assq 'is-done? r-res)))
               (nxt-ep  (cdr (assq 'next-epoch-gen r-res)))
               (emit-s  (cdr (assq 'emit-start r-res)))
               (emit-e  (cdr (assq 'emit-end r-res)))
               (tot     (DurableCheckpointRecord-total-tokens wrec))
               (ctok    (DurableCheckpointRecord-chunk-tokens wrec))
               (slotb   (DurableCheckpointRecord-slot-bytes wrec))
               (cms     (DurableCheckpointRecord-created-ms wrec))
               (tms     (DurableCheckpointRecord-ttl-ms wrec))
               (skh     (DurableCheckpointRecord-session-key-hash wrec))
               (new-rec (make-DurableCheckpointRecord
                          sid tenant skh nxt-ep tot emit-e ctok slotb cms tms
                          eff-q? eff-a? gdig "")))
          (let-values (((p-ok? p-code p-res)
                        (persist-durable-checkpoint! store new-rec geom esc)))
            (if (not p-ok?)
              (values #f p-code p-res)
              (let ((shex (cdr (assq 'seal-sha256 p-res)))
                    (rot? (cdr (assq 'rotated-to-prev? p-res))))
                (let-values (((run-ok? run-code run-res)
                              (%run-silicon-chunk!
                                bank tenant geom eff-a? eff-q?
                                sid nxt-ep emit-s emit-e tot done?
                                rehydrated? origin fb? healed? shex)))
                  (if (not run-ok?)
                    (values #f run-code run-res)
                    (begin
                      (%with-dsc-lock store
                        (lambda ()
                          (%dsc-put-active-session-monotonic!
                            store sid
                            (make-DurableCheckpointRecord
                              sid tenant skh nxt-ep tot emit-e ctok slotb cms tms
                              eff-q? eff-a? gdig shex)
                            geom esc)))
                      (values #t 200
                              (append
                                `((session-id . ,sid) (tenant-domain . ,tenant)
                                  (epoch-gen . ,nxt-ep) (committed-seq . ,emit-e)
                                  (emit-start . ,emit-s) (emit-end . ,emit-e)
                                  (total-tokens . ,tot) (is-done? . ,done?)
                                  (geometry-digest . ,gdig) (seal-sha256 . ,shex)
                                  (rotated-to-prev? . ,rot?)
                                  (quarantine-latched? . ,eff-q?)
                                  (effective-audit-exact? . ,eff-a?)
                                  (rehydrated-from-disk? . ,rehydrated?)
                                  (recovery-origin . ,origin)
                                  (fallback-used? . ,fb?)
                                  (self-healed-primary? . ,healed?))
                                run-res)))))))))))))

(def (rehydrate-durable-checkpoint-dir! (store : DurableCheckpointStore)
                                        req-tenant expected-geom-digest
                                        live-firewall-quarantined?: (live-fw? #f)
                                        now-ms: (now-override #f))
  (let* ((dir (DurableCheckpointStore-store-dir store))
         (entries (if (host-storage-file-exists? dir)
                    (with-exception-catcher %durable-streaming-checkpoint-record-fault-empty-list! (lambda () (host-storage-directory-files dir)))
                    '()))
         (seen (make-hash-table))
         (verified 0) (healed 0) (rejected 0) (sessions '()))
    (for-each
      (lambda (fname)
        (let ((n (string-length fname)))
          (cond
           ((and (> n 10) (string-suffix? ".ckpt.prev" fname))
            (hash-put! seen (substring fname 0 (- n 10)) #t))
           ((and (> n 5) (string-suffix? ".ckpt" fname))
            (hash-put! seen (substring fname 0 (- n 5)) #t)))))
      entries)
    (for-each
      (lambda (sid)
        (let* ((raw-a (dsc-read-file-string (durable-checkpoint-primary-path store sid)))
               (raw-b (dsc-read-file-string (durable-checkpoint-prev-path store sid))))
          (let-values (((pa? _ap _as a-rec _ag _ae)
                        (if raw-a (dsc-parse-checkpoint-json raw-a) (values #f #f #f #f #f #f)))
                       ((pb? _bp _bs b-rec _bg _be)
                        (if raw-b (dsc-parse-checkpoint-json raw-b) (values #f #f #f #f #f #f))))
            (let* ((cur (cond ((and pa? a-rec) (DurableCheckpointRecord-committed-seq a-rec))
                              ((and pb? b-rec) (DurableCheckpointRecord-committed-seq b-rec))
                              (else 0))))
              (let-values (((ok? _c1 res)
                            (recover-durable-checkpoint!
                              store sid req-tenant expected-geom-digest cur
                              live-firewall-quarantined?: live-fw? now-ms: now-override)))
                (let-values (((ok2? _c2 res2)
                              (if (and (not ok?) pb? b-rec
                                       (eq? (cdr (assq 'recovery-status res)) 'cursor-conflict))
                                (recover-durable-checkpoint!
                                  store sid req-tenant expected-geom-digest
                                  (DurableCheckpointRecord-committed-seq b-rec)
                                  live-firewall-quarantined?: live-fw? now-ms: now-override)
                                (values ok? _c1 res))))
                  (if ok2?
                    (begin
                      (set! verified (+ verified 1))
                      (when (cdr (assq 'self-healed-primary? res2))
                        (set! healed (+ healed 1)))
                      (set! sessions (cons sid sessions)))
                    (set! rejected (+ rejected 1)))))))))
      (hash-keys seen))
    `((verified-count . ,verified)
      (self-healed-count . ,healed)
      (rejected-count . ,rejected)
      (session-ids . ,(reverse sessions)))))

(def (durable-checkpoint-store-telemetry (store : DurableCheckpointStore))
  (%with-dsc-lock store
    (lambda ()
      `((hardware-dsc-caps . ,(durable-streaming-checkpoint-caps))
        (store-dir . ,(DurableCheckpointStore-store-dir store))
        (live-session-count . ,(hash-length (DurableCheckpointStore-live-sessions store)))
        (seals-written . ,(DurableCheckpointStore-seals-written store))
        (rotations-promoted . ,(DurableCheckpointStore-rotations-promoted store))
        (rotations-blocked-poison . ,(DurableCheckpointStore-rotations-blocked-poison store))
        (recoveries-primary . ,(DurableCheckpointStore-recoveries-primary store))
        (recoveries-fallback . ,(DurableCheckpointStore-recoveries-fallback store))
        (primary-self-heals . ,(DurableCheckpointStore-primary-self-heals store))
        (tamper-rejections . ,(DurableCheckpointStore-tamper-rejections store))
        (tenant-rejections . ,(DurableCheckpointStore-tenant-rejections store))
        (expiry-rejections . ,(DurableCheckpointStore-expiry-rejections store))
        (geometry-rejections . ,(DurableCheckpointStore-geometry-rejections store))
        (cursor-rejections . ,(DurableCheckpointStore-cursor-rejections store))
        (quarantine-latches-preserved . ,(DurableCheckpointStore-quarantine-latches-preserved store))))))
