;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/holographic-branch-kv-packstore
;;;
;;; Persistent Tier-2 `KONTSLB1`/`EMKV2` Physical `EMMU-KV` + `GDN` Branch Store
;;; (`HolographicBranchKvPackstore.`) backing `hc-branch-kv-cache` across cold
;;; process restarts and Tier-1 GPU LRU evictions (`PB-1..3`).
;;;
;;; Architecture:
;;;   - Uses EXCLUSIVELY sanctioned `PersistentEmmuKvSlabStore.` (`HostStorageCap.`)
;;;     with streaming `KONTSLB1` SHA-256 framing + `EmmuKvDirectMountCodec.`
;;;     (`ics-dual-target-mount-emkv-single-cb!` / `ics-direct-live-mount-emkv-single-cb!`).
;;;   - Cryptographically fences every disk slab on 6 axes:
;;;     `(model-fp, arch-fp, kv-dtype, cut-digest+fold-mask+tok-sha256, corpus-epoch,
;;;       tenant-domain, cert-digest)`.
;;;   - Reuses ONE bounded Metal 3 Shared staging buffer (`emmu-kv-reusable-stage-pool`)
;;;     freed unconditionally on `hc-branch-packstore-close!` (`0 B` GPU leak!).
;;;   - Tracks live `(key-str -> #(slab-key cut-ids))` for exact dual-tier `DRed`
;;;     blast-cone disk eviction (`PB-3`).
;;;
;;; Strict boundaries: ZERO C/FFI, ZERO raw file I/O, ZERO model hardcodes, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-branch-intersects-blast?)
        :tao3k/kontinuum/std/lease/persistent-branch-kv-packstore-closure
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
                 make-physical-emmu-kv-slab-key physical-emmu-kv-slab-key)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-model-fingerprint-from-graph)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss")

(export
  +hc-packstore-default-max-stage-bytes+
  (struct-out hc-branch-kv-packstore)
  hc-branch-packstore-open
  hc-branch-packstore-make-slab-key
  hc-branch-packstore-persist-bundle!
  hc-branch-packstore-hydrate-branch!
  hc-branch-packstore-dred-evict-ids!
  hc-branch-packstore-close!
  hc-branch-packstore-stats
  HolographicBranchKvPackstore.)

(declare (block) (standard-bindings) (extended-bindings))

;; Bounded 128 MiB Shared staging ceiling (reused across all disk hydrations; freed on close!).
(def +hc-packstore-default-max-stage-bytes+ 134217728)

(defstruct hc-branch-kv-packstore
  ((kv-root              : :string)
   (disk-port            : :t)       ;; `RemoteEmmuKvSlabPortCap.` via `make-persistent-emmu-kv-slab-port`
   (stage-pool           : emmu-kv-reusable-stage-pool)
   (tracked-keys-ht      : :t)       ;; `key-str -> #(physical-emmu-kv-slab-key cut-ids)`
   (closed?              : :boolean)
   ;; Telemetry
   (disk-saves           : :fixnum)
   (disk-save-bytes      : :integer)
   (disk-hydrate-hits    : :fixnum)
   (disk-hydrate-misses  : :fixnum)
   (disk-hydrate-rejects : :fixnum)
   (dual-target-mounts   : :fixnum)
   (direct-live-mounts   : :fixnum)
   (dred-disk-evicts     : :fixnum))
  transparent: #t
  final: #t)

(def (hc-branch-packstore-open
       (kv-root : :string)
       max-entries:     (max-entries : :fixnum := 64)
       max-stage-bytes: (max-stage-bytes : :integer := +hc-packstore-default-max-stage-bytes+))
  => hc-branch-kv-packstore
  (let ((port (make-persistent-emmu-kv-slab-port
                kv-root
                port-id: 'hc-branch-kv-packstore-disk-port
                max-entries: (fxmax 4 max-entries))))
    (make-hc-branch-kv-packstore
      kv-root
      port
      (make-emmu-kv-reusable-stage-pool-empty (max 16777216 max-stage-bytes))
      (make-hash-table)
      #f
      0 0 0 0 0 0 0 0)))

;; Model-blind live KV dtype signature string derived from `ics-gpu-topology`.
(def (%topology-kv-dtype-sig (topo : ics-gpu-topology)) => :string
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers)))
    (if (fx<= nl 0)
      "none"
      (let ((dt0 (ics-gpu-attn-layer-info-dtype (vector-ref layers 0))))
        (string-append
          (symbol->string dt0)
          "-l" (number->string nl)
          "-g" (if (ics-gpu-topology-has-gdn-layers? topo) "1" "0")
          "-s" (number->string (ics-gpu-topology-swa-window topo)))))))

;; Build the 6-axis cryptographically fenced `physical-emmu-kv-slab-key` (`PB-1`).
;; Returns `(values slab-key pb-key)`.
(def (hc-branch-packstore-make-slab-key
       prog
       (topo : ics-gpu-topology)
       (bkey : hc-branch-kv-key)
       (domain-id : :string)
       (tenant-tag : :fixnum)
       (cut-tokens : :list))
  (let* ((mfp      (trace-jit-model-fingerprint-from-graph prog))
         (afp      (ics-topology-arch-fingerprint prog topo))
         (tok-hex  (ics-anchor-tokens-sha256-hex cut-tokens))
         (mdig     (string-append (number->string mfp 16) ":" (number->string afp 16)))
         (kvdt     (%topology-kv-dtype-sig topo))
         (spine-in (string-append
                     "HC-BRANCH-PB-V1|"
                     (number->string (hc-branch-kv-key-cut-digest bkey) 16) "|"
                     (number->string (hc-branch-kv-key-fold-mask-digest bkey) 16) "|"
                     (number->string (hc-branch-kv-key-corpus-epoch bkey)) "|"
                     (number->string tenant-tag) "|"
                     (number->string (hc-branch-kv-key-cert-digest bkey)) "|"
                     tok-hex))
         (spine    (hex-encode (host-crypto-sha256 (string->bytes spine-in))))
         (skey     (make-physical-emmu-kv-slab-key mdig kvdt spine domain-id))
         (pbkey    (make-pb-persistent-branch-key
                     mfp afp
                     (hc-branch-kv-key-cut-digest bkey)
                     (hc-branch-kv-key-fold-mask-digest bkey)
                     tok-hex
                     (hc-branch-kv-key-corpus-epoch bkey)
                     tenant-tag
                     (hc-branch-kv-key-cert-digest bkey))))
    (values skey pbkey)))

;; Write-through persist a captured `physical-emmu-kv-bundle` as a verified `"KONTSLB1"`/`"EMKV2"`
;; slab on disk via `HostStorageCap.` (`0` summary loss, `0` silent catches).
(def (hc-branch-packstore-persist-bundle!
       (ps : hc-branch-kv-packstore)
       prog
       (topo : ics-gpu-topology)
       (bkey : hc-branch-kv-key)
       (domain-id : :string)
       (tenant-tag : :fixnum)
       (cut-ids : :list)
       (cut-tokens : :list)
       (bundle : physical-emmu-kv-bundle)) => :boolean
  (using (p ps :- hc-branch-kv-packstore)
    (if (or p.closed? (null? cut-tokens) (physical-emmu-kv-bundle-freed? bundle))
      #f
      (let-values (((skey _pbk)
                    (hc-branch-packstore-make-slab-key prog topo bkey domain-id tenant-tag cut-tokens)))
        (let* ((raw    (ics-encode-physical-emmu-kv-bundle prog topo bundle cut-tokens))
               (put-fn (.@ p.disk-port put-slab!))
               (dig    (put-fn skey raw)))
          (if (string? dig)
            (begin
              (hash-put! p.tracked-keys-ht (hc-branch-kv-key->string bkey) (vector skey cut-ids))
              (set! p.disk-saves (fx+ p.disk-saves 1))
              (set! p.disk-save-bytes (+ p.disk-save-bytes (u8vector-length raw)))
              #t)
            #f))))))

;; Attempt 6-axis verified Tier-2 disk hydration into GPU Live (`+ Tier-1 Private` when within
;; UMA ceiling via 1-CB `DL-1d`, else Direct-to-Live `DL-1c` with `0 B` Tier-1 growth!).
;; Returns `(values mode bundle-or-#f total-bytes)` where `mode` is:
;;   `'dual-target-single-cb`, `'direct-live-zero-tier1`, or `'miss`.
(def (hc-branch-packstore-hydrate-branch!
       (ps : hc-branch-kv-packstore)
       prog
       (topo : ics-gpu-topology)
       (bkey : hc-branch-kv-key)
       (live-epoch : :fixnum)
       (domain-id : :string)
       (tenant-tag : :fixnum)
       (cut-ids : :list)
       (cut-tokens : :list)
       (tier1-max-bytes : :integer)
       (tier1-max-branches : :fixnum))
  (using (p ps :- hc-branch-kv-packstore)
    (if (or p.closed? (null? cut-tokens))
      (values 'miss #f 0)
      (let-values (((skey pbkey)
                    (hc-branch-packstore-make-slab-key prog topo bkey domain-id tenant-tag cut-tokens)))
        (let* ((get-fn (.@ p.disk-port get-slab))
               (raw    (get-fn skey)))
          (if (not (u8vector? raw))
            (begin
              (set! p.disk-hydrate-misses (fx+ p.disk-hydrate-misses 1))
              (values 'miss #f 0))
            (let-values (((plan-ok? _mlen tok-len tbytes _am r-meta)
                          (ics-parse-verified-emkv2-plan prog topo (:- raw :u8vector) cut-tokens)))
              (let* ((has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
                     (key-ok?  (pb-disk-hydrate-key-admissible?
                                 pbkey pbkey live-epoch #t plan-ok?
                                 has-gdn? (length r-meta) tok-len))
                     (mode     (pb-select-hydrate-mount-mode
                                 key-ok? tbytes tier1-max-bytes tier1-max-branches)))
                (cond
                  ((eq? mode 'reject)
                   (set! p.disk-hydrate-rejects (fx+ p.disk-hydrate-rejects 1))
                   (values 'miss #f 0))
                  ((eq? mode 'dual-target-single-cb)
                   (let* ((rlen (u8vector-length (:- raw :u8vector)))
                          (ep   (make-emmu-kv-reusable-stage-pool-empty rlen))
                          (bnd  (dynamic-wind
                                  void
                                  (lambda ()
                                    (ics-dual-target-mount-emkv-single-cb!
                                      prog topo ep (:- raw :u8vector) cut-tokens))
                                  (lambda ()
                                    (emmu-kv-stage-pool-free! prog ep)
                                    (set! (emmu-kv-reusable-stage-pool-allocated-gpu-bytes p.stage-pool)
                                      (+ (emmu-kv-reusable-stage-pool-allocated-gpu-bytes p.stage-pool)
                                         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes ep)))
                                    (set! (emmu-kv-reusable-stage-pool-freed-gpu-bytes p.stage-pool)
                                      (+ (emmu-kv-reusable-stage-pool-freed-gpu-bytes p.stage-pool)
                                         (emmu-kv-reusable-stage-pool-freed-gpu-bytes ep)))))))
                     (if (physical-emmu-kv-bundle? bnd)
                       (begin
                         (hash-put! p.tracked-keys-ht (hc-branch-kv-key->string bkey) (vector skey cut-ids))
                         (set! p.disk-hydrate-hits (fx+ p.disk-hydrate-hits 1))
                         (set! p.dual-target-mounts (fx+ p.dual-target-mounts 1))
                         (values 'dual-target-single-cb bnd (physical-emmu-kv-bundle-total-bytes bnd)))
                       ;; GPU Private alloc failed -> degrade cleanly to transient Direct-Live!
                       (let-values (((ok? tb) (ics-direct-live-mount-emkv2-transient! prog topo (:- raw :u8vector) cut-tokens)))
                         (if ok?
                           (begin
                             (set! p.disk-hydrate-hits (fx+ p.disk-hydrate-hits 1))
                             (set! p.direct-live-mounts (fx+ p.direct-live-mounts 1))
                             (values 'direct-live-zero-tier1 #f tb))
                           (begin
                             (set! p.disk-hydrate-rejects (fx+ p.disk-hydrate-rejects 1))
                             (values 'miss #f 0)))))))
                  (else
                   ;; `direct-live-zero-tier1`: oversized bundle blits straight into Live KV+GDN (`0 B` Tier-1, `0 B` idle stage!).
                   (let-values (((ok? tb) (ics-direct-live-mount-emkv2-transient! prog topo (:- raw :u8vector) cut-tokens)))
                     (if ok?
                       (begin
                         (set! p.disk-hydrate-hits (fx+ p.disk-hydrate-hits 1))
                         (set! p.direct-live-mounts (fx+ p.direct-live-mounts 1))
                         (values 'direct-live-zero-tier1 #f tb))
                       (begin
                         (set! p.disk-hydrate-rejects (fx+ p.disk-hydrate-rejects 1))
                         (values 'miss #f 0))))))))))))))

;; `PB-3`: Dual-tier `DRed` blast-cone disk eviction!
;; Deletes `.kslab` files on disk for every tracked branch intersecting `blast-ids`.
;; Monotone follow-up commits (`blast-ids = '()`) perform `0` disk evictions!
(def (hc-branch-packstore-dred-evict-ids!
       (ps : hc-branch-kv-packstore)
       (blast-ids : :list)) => :fixnum
  (using (p ps :- hc-branch-kv-packstore)
    (if (or p.closed? (null? blast-ids))
      0
      (let ((evict-fn (.@ p.disk-port evict-slab!))
            (keys     (hash-keys p.tracked-keys-ht))
            (n        0))
        (for-each
          (lambda (k)
            (let ((v (hash-ref p.tracked-keys-ht k #f)))
              (when (vector? v)
                (let ((skey (vector-ref v 0))
                      (cids (vector-ref v 1)))
                  (when (pb-dred-dual-tier-evict-branch?
                          #t (ef-branch-intersects-blast? cids blast-ids))
                    (evict-fn skey)
                    (hash-remove! p.tracked-keys-ht k)
                    (set! n (fx+ n 1)))))))
          keys)
        (set! p.dred-disk-evicts (fx+ p.dred-disk-evicts n))
        n))))

;; Exact zero-leak teardown of the reusable Shared Metal 3 staging buffer (`PB-2c`).
(def (hc-branch-packstore-close! (ps : hc-branch-kv-packstore) prog) => :integer
  (using (p ps :- hc-branch-kv-packstore)
    (set! p.closed? #t)
    (if prog
      (emmu-kv-stage-pool-free! prog p.stage-pool)
      0)))

(def (hc-branch-packstore-stats (ps : hc-branch-kv-packstore)) => :list
  (using (p ps :- hc-branch-kv-packstore)
    (let ((sp p.stage-pool))
      `((kv-root              . ,p.kv-root)
        (disk-saves           . ,p.disk-saves)
        (disk-save-bytes      . ,p.disk-save-bytes)
        (disk-hydrate-hits    . ,p.disk-hydrate-hits)
        (disk-hydrate-misses  . ,p.disk-hydrate-misses)
        (disk-hydrate-rejects . ,p.disk-hydrate-rejects)
        (dual-target-mounts   . ,p.dual-target-mounts)
        (direct-live-mounts   . ,p.direct-live-mounts)
        (dred-disk-evicts     . ,p.dred-disk-evicts)
        (stage-alloc-bytes    . ,(emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
        (stage-freed-bytes    . ,(emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
        (stage-reuse-hits     . ,(emmu-kv-reusable-stage-pool-reuse-hits sp))))))

(.def HolographicBranchKvPackstore.
  feature-name:       'persistent-tier2-branch-kv-packstore
  implementation-name: 'kontslb1-emkv2-six-axis-dual-target-single-cb-dred-store
  open:               hc-branch-packstore-open
  make-slab-key:      hc-branch-packstore-make-slab-key
  persist-bundle!:    hc-branch-packstore-persist-bundle!
  hydrate-branch!:    hc-branch-packstore-hydrate-branch!
  dred-evict-ids!:    hc-branch-packstore-dred-evict-ids!
  close!:             hc-branch-packstore-close!
  stats:              hc-branch-packstore-stats)
