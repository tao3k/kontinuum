;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-emmu-kv-slab-codec
;;;
;;; Constitutional Law 22 — Model-Blind Physical `EMUU-KV` + `GDN` Recurrent State
;;; Binary Slab Codec (`"EMKV2"` inside `"KONTSLB1"`).
;;;
;;; Architecture (`Theorems T3-2a..2d`, `PF-1c`, `[RED-NEG-PF-3..7]`):
;;;   - Captures, mounts, frees, serializes, and verifies BOTH:
;;;       1. All unique attention-layer `EMUU-KV` K/V slabs (`Gemma-4`: 25 SWA +
;;;          5 Global; `OpenJEV-4B`: 8 Global), AND
;;;       2. All recurrent state buffers (`gpu-program-recur-entries`, e.g.,
;;;          `OpenJEV-4B`'s 24 GDN recurrence + 24 Conv1D buffers) so hybrid
;;;          `GDN + Global` models enjoy exact `cut_reprefill = 0` Tier-1/Tier-2
;;;          warm reload (`Theorem T3-2d`).
;;;   - Stages Private Metal 3 GPU buffers through ONE temporary Shared staging
;;;     buffer (`1 CB` batched blit + single `read-u8!` / `write-u8!`) guarded by
;;;     `dynamic-wind` for literal `0 B` GPU leak even on verification failure!
;;;   - Zero raw file I/O, zero FFI, zero raw `box`, zero hardcoded model shapes.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 hex-encode u8-slice=?)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        "./epistemic-emmu-kv-slab-verify.ss")

(export
  +emkv-codec-magic+
  +emkv-codec-version+
  +emkv-stream-chunk-bytes+
  (struct-out physical-emmu-kv-bundle)
  (struct-out emkv-cpu-topology-spec)
  ics-capture-emkv-cpu-topology-spec
  ics-verify-emkv2-payload-cpu
  ics-parse-verified-emkv2-plan
  ics-submit-blit-list-1cb!
  ics-layer-checkpoint-span
  ics-emmu-kv-checkpoint-admissible?
  ics-topology-arch-fingerprint
  ics-anchor-tokens-sha256-hex
  ics-physical-emmu-kv-bundle-byte-size
  ics-capture-physical-emmu-kv-bundle!
  ics-mount-physical-emmu-kv-bundle!
  ics-free-physical-emmu-kv-bundle!
  ics-encode-physical-emmu-kv-bundle
  ics-decode-and-upload-physical-emmu-kv-bundle!
  ics-direct-live-mount-emkv2-transient!
  EmmuKvPhysicalSlabCodec.)

;; Capture origin-aligned attention `EMUU-KV` slab using `ZP-1c` SWA-tail bound (`1 CB`)!
(def (%capture-origin-checkpoint-slab! prog (topo : ics-gpu-topology) (tok-len : :fixnum))
  => ics-emmu-kv-slab
  (unless (ics-emmu-kv-checkpoint-admissible? topo tok-len)
    (error "ics-capture-physical-emmu-kv-bundle!: origin checkpoint exceeds Global kv-cap" tok-len))
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers))
         (seen   (make-hash-table))
         (bufs   '())
         (blits  '())
         (tot-b  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (unless (hash-key? seen ly.k-bid)
          (hash-put! seen ly.k-bid #t)
          (let-values (((sp-st sp-len) (ics-layer-checkpoint-span ly tok-len)))
            (let* ((kb   (ics-layer-emmu-kv-slab-byte-size ly sp-len))
                   (ksnp (gpu-prog-alloc-raw-buf! prog kb 1))
                   (vsnp (gpu-prog-alloc-raw-buf! prog kb 1)))
              (set! tot-b (+ tot-b (* 2 kb)))
              (set! bufs (cons (vector i ksnp vsnp kb) bufs))
              (if (eq? ly.dtype 'f16)
                (let ((src-off (fx* sp-st ly.h-kv ly.head-dim 2)))
                  (set! blits (cons (vector ly.k-bid src-off ksnp 0 kb) blits))
                  (set! blits (cons (vector ly.v-bid src-off vsnp 0 kb) blits)))
                (let ((head-slice-b (fx* sp-len ly.head-dim 4)))
                  (do ((h 0 (fx+ h 1))) ((fx>= h ly.h-kv))
                    (let ((src-off (fx* (fx+ (fx* h ly.kv-cap) sp-st) ly.head-dim 4))
                          (dst-off (fx* h head-slice-b)))
                      (set! blits (cons (vector ly.k-bid src-off ksnp dst-off head-slice-b) blits))
                      (set! blits (cons (vector ly.v-bid src-off vsnp dst-off head-slice-b) blits)))))))))))
    (unless (%submit-blit-list-1cb! prog (reverse blits))
      (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1)) (gpu-prog-free-buf! prog (vector-ref e 2))) bufs)
      (error "ics-capture-physical-emmu-kv-bundle!: 1-CB origin capture blit failed"))
    (make-ics-emmu-kv-slab tok-len 0 tot-b (reverse bufs) #f)))

;; Mount origin-aligned attention `EMUU-KV` slab back to exact `ZP-1c` offsets (`1 CB`) + `PF-1c`!
(def (%mount-origin-checkpoint-slab!
       prog (topo : ics-gpu-topology) (slab : ics-emmu-kv-slab) (total-mounted : :fixnum)) => :boolean
  (using (sb slab :- ics-emmu-kv-slab)
    (if (or sb.freed?
            (not (ics-emmu-kv-checkpoint-admissible? topo sb.token-len))
            (not (ics-emmu-kv-checkpoint-admissible? topo total-mounted)))
      #f
      (let* ((layers (ics-gpu-topology-attn-layers topo))
             (blits  '()))
        (for-each
          (lambda (ent)
            (let* ((li   (:- (vector-ref ent 0) :fixnum))
                   (ksnp (:- (vector-ref ent 1) :fixnum))
                   (vsnp (:- (vector-ref ent 2) :fixnum))
                   (kb   (:- (vector-ref ent 3) :fixnum))
                   (ly   (vector-ref layers li)))
              (let-values (((sp-st sp-len) (ics-layer-checkpoint-span ly sb.token-len)))
                (using (l ly :- ics-gpu-attn-layer-info)
                  (if (eq? l.dtype 'f16)
                    (let ((dst-off (fx* sp-st l.h-kv l.head-dim 2)))
                      (set! blits (cons (vector ksnp 0 l.k-bid dst-off kb) blits))
                      (set! blits (cons (vector vsnp 0 l.v-bid dst-off kb) blits)))
                    (let ((head-slice-b (fx* sp-len l.head-dim 4)))
                      (do ((h 0 (fx+ h 1))) ((fx>= h l.h-kv))
                        (let ((src-off (fx* h head-slice-b))
                              (dst-off (fx* (fx+ (fx* h l.kv-cap) sp-st) l.head-dim 4)))
                          (set! blits (cons (vector ksnp src-off l.k-bid dst-off head-slice-b) blits))
                          (set! blits (cons (vector vsnp src-off l.v-bid dst-off head-slice-b) blits))))))))))
          sb.layer-bufs)
        (and (%submit-blit-list-1cb! prog (reverse blits))
             (begin (gpu-prog-invalidate-emuu-kv-from! prog 0) #t))))))

;; Capture attention `EMUU-KV` + optional GDN/Conv recurrent GPU state into a single bundle.
(def (ics-capture-physical-emmu-kv-bundle!
       prog (topo : ics-gpu-topology) (src-pos : :fixnum) (tok-len : :fixnum))
  => physical-emmu-kv-bundle
  (let* ((slab   (if (fx= src-pos 0)
                   (%capture-origin-checkpoint-slab! prog topo tok-len)
                   (ics-capture-emmu-kv-slab! prog topo src-pos tok-len)))
         (rspecs (%recur-live-specs prog))
         (rsnaps '())
         (rblits '())
         (rbytes 0))
    (for-each
      (lambda (rs)
        (let* ((lbid (:- (vector-ref rs 1) :fixnum))
               (sz   (:- (vector-ref rs 2) :fixnum))
               (sbid (gpu-prog-alloc-raw-buf! prog sz 1)))
          (set! rbytes (+ rbytes sz))
          (set! rsnaps (cons (vector lbid sbid sz) rsnaps))
          (set! rblits (cons (vector lbid 0 sbid 0 sz) rblits))))
      rspecs)
    (when (pair? rblits)
      (unless (%submit-blit-list-1cb! prog (reverse rblits))
        (ics-free-emmu-kv-slab! prog slab)
        (for-each (lambda (rs) (gpu-prog-free-buf! prog (:- (vector-ref rs 1) :fixnum))) rsnaps)
        (error "ics-capture-physical-emmu-kv-bundle!: recurrent 1-CB capture blit failed")))
    (make-physical-emmu-kv-bundle
      slab (reverse rsnaps) (+ (ics-emmu-kv-slab-total-bytes slab) rbytes) #f)))

;; Mount attention `EMUU-KV` + optional GDN/Conv recurrent GPU state back to live GPU (`1 CB` each)
;; AND enforce `PF-1c` (`gpu-prog-invalidate-emuu-kv-from! prog dst-pos`).
(def (ics-mount-physical-emmu-kv-bundle!
       prog (topo : ics-gpu-topology) (bnd : physical-emmu-kv-bundle)
       (dst-pos : :fixnum) (total-mounted : :fixnum)) => :boolean
  (using (b bnd :- physical-emmu-kv-bundle)
    (if b.freed?
      #f
      (and (if (fx= dst-pos 0)
             (%mount-origin-checkpoint-slab! prog topo b.slab total-mounted)
             (ics-mount-emmu-kv-slab! prog topo b.slab dst-pos total-mounted))
           (if (null? b.recur-snaps)
             #t
             (let ((blits (map (lambda (rs)
                                 (vector (:- (vector-ref rs 1) :fixnum) 0
                                         (:- (vector-ref rs 0) :fixnum) 0
                                         (:- (vector-ref rs 2) :fixnum)))
                               b.recur-snaps)))
               (%submit-blit-list-1cb! prog blits)))))))

;; Explicit zero-leak release of BOTH attention & recurrent GPU snapshot buffers (`T3-2a`).
(def (ics-free-physical-emmu-kv-bundle! prog (bnd : physical-emmu-kv-bundle)) => :integer
  (using (b bnd :- physical-emmu-kv-bundle)
    (if b.freed?
      0
      (let ((freed-a (ics-free-emmu-kv-slab! prog b.slab))
            (freed-r 0))
        (for-each
          (lambda (rs)
            (let ((sbid (:- (vector-ref rs 1) :fixnum))
                  (sz   (:- (vector-ref rs 2) :fixnum)))
              (when (fx>= sbid 0) (gpu-prog-free-buf! prog sbid))
              (set! freed-r (+ freed-r sz))))
          b.recur-snaps)
        (set! b.freed? #t)
        (set! b.recur-snaps '())
        (+ freed-a freed-r)))))

;; Serialize a GPU-resident `physical-emmu-kv-bundle` into ONE flat `"EMKV2"` `u8vector`
;; via ONE Shared staging buffer (`1 CB` GPU blit + single `read-u8!`, `0 B` GPU leak!).
(def (ics-encode-physical-emmu-kv-bundle
       prog (topo : ics-gpu-topology) (bnd : physical-emmu-kv-bundle) (anchor-tokens : :list))
  => :u8vector
  (using (b bnd :- physical-emmu-kv-bundle)
    (when b.freed? (error "ics-encode-physical-emmu-kv-bundle: bundle already freed"))
    (let* ((layers   (ics-gpu-topology-attn-layers topo))
           (lbufs    (ics-emmu-kv-slab-layer-bufs b.slab))
           (rsnaps   b.recur-snaps)
           (n-attn   (length lbufs))
           (n-rec    (length rsnaps))
           (n-toks   (length anchor-tokens))
           (arch-fp  (ics-topology-arch-fingerprint prog topo))
           (tbytes   (:- b.total-bytes :fixnum))
           (meta-len (fx+ +emkv-hdr-bytes+ (fx* n-toks 4) (fx* n-attn 12) (fx* n-rec 8)))
           (out      (make-u8vector (fx+ meta-len tbytes) 0)))
      ;; 1. Write 40-byte `"EMKV2"` header
      (subu8vector-move! +emkv-codec-magic+ 0 8 out 0)
      (%put-u32-le! out 8  +emkv-codec-version+)
      (%put-u32-le! out 12 (ics-emmu-kv-slab-token-len b.slab))
      (%put-u32-le! out 16 n-attn)
      (%put-u32-le! out 20 n-rec)
      (%put-u32-le! out 24 n-toks)
      (%put-u32-le! out 28 arch-fp)
      (%put-u64-le! out 32 tbytes)
      ;; 2. Write exact anchor token sequence
      (let ((off +emkv-hdr-bytes+))
        (for-each
          (lambda (tid) (%put-u32-le! out off (:- tid :fixnum)) (set! off (fx+ off 4)))
          anchor-tokens)
        ;; 3. Write attention layer descriptors & plan 1-CB stage blits
        (let ((blits '()) (soff 0))
          (for-each
            (lambda (ent)
              (let* ((li   (:- (vector-ref ent 0) :fixnum))
                     (ksnp (:- (vector-ref ent 1) :fixnum))
                     (vsnp (:- (vector-ref ent 2) :fixnum))
                     (kb   (:- (vector-ref ent 3) :fixnum))
                     (dt   (ics-gpu-attn-layer-info-dtype (vector-ref layers li))))
                (%put-u32-le! out off li)
                (%put-u32-le! out (fx+ off 4) kb)
                (%put-u32-le! out (fx+ off 8) (%dtype->code dt))
                (set! off (fx+ off 12))
                (set! blits (cons (vector ksnp 0 -1 soff kb) blits))
                (set! soff (fx+ soff kb))
                (set! blits (cons (vector vsnp 0 -1 soff kb) blits))
                (set! soff (fx+ soff kb))))
            lbufs)
          ;; 4. Write recurrent buffer descriptors & append 1-CB stage blits
          (let ((ri 0))
            (for-each
              (lambda (rs)
                (let ((sbid (:- (vector-ref rs 1) :fixnum))
                      (sz   (:- (vector-ref rs 2) :fixnum)))
                  (%put-u32-le! out off ri)
                  (%put-u32-le! out (fx+ off 4) sz)
                  (set! off (fx+ off 8))
                  (set! ri (fx+ ri 1))
                  (set! blits (cons (vector sbid 0 -1 soff sz) blits))
                  (set! soff (fx+ soff sz))))
              rsnaps))
          ;; 5. Stage Private GPU buffers through ONE bounded `<= 16 MiB` Shared staging
          ;;    buffer (zero 200+ MiB wired VM compressor stalls!) and stream into `out`.
          (when (fx> tbytes 0)
            (let* ((ord-blits (reverse blits))
                   (max-nb    (let lp ((xs ord-blits) (mx 1))
                                (if (null? xs) mx (lp (cdr xs) (fxmax mx (:- (vector-ref (car xs) 4) :fixnum))))))
                   (stage-cap (fxmin tbytes (fxmax +emkv-stage-cap-bytes+ max-nb)))
                   (stage     (gpu-prog-alloc-raw-buf! prog stage-cap 0))
                   (xlen      (fxmin stage-cap +emkv-stream-chunk-bytes+))
                   (xfer      (make-u8vector xlen 0)))
              (when (fx< stage 0)
                (error "ics-encode-physical-emmu-kv-bundle: Shared staging alloc failed" stage-cap))
              (dynamic-wind
                void
                (lambda ()
                  (let lp-batch ((rem ord-blits))
                    (when (pair? rem)
                      (let collect ((xs rem) (soff 0) (b-blits '()) (copies '()))
                        (if (and (pair? xs)
                                 (or (null? b-blits)
                                     (fx<= (fx+ soff (:- (vector-ref (car xs) 4) :fixnum)) stage-cap)))
                          (let* ((bl   (car xs))
                                 (sbid (:- (vector-ref bl 0) :fixnum))
                                 (spos (:- (vector-ref bl 1) :fixnum))
                                 (doff (:- (vector-ref bl 3) :fixnum))
                                 (nb   (:- (vector-ref bl 4) :fixnum)))
                            (collect (cdr xs) (fx+ soff nb)
                                     (cons (vector sbid spos stage soff nb) b-blits)
                                     (cons (vector soff doff nb) copies)))
                          (begin
                            (unless (%submit-blit-list-1cb! prog (reverse b-blits))
                              (error "ics-encode-physical-emmu-kv-bundle: bounded GPU->stage blit failed"))
                            (for-each
                              (lambda (cp)
                                (let ((st-o (:- (vector-ref cp 0) :fixnum))
                                      (out-o (:- (vector-ref cp 1) :fixnum))
                                      (nb   (:- (vector-ref cp 2) :fixnum)))
                                  (let rlp ((p 0))
                                    (when (fx< p nb)
                                      (let* ((k  (fxmin xlen (fx- nb p)))
                                             (rc (gpu-prog-read-u8! prog stage (fx+ st-o p) xfer k)))
                                        (when (fx< rc 0)
                                          (error "ics-encode-physical-emmu-kv-bundle: gpu-prog-read-u8! failed" rc))
                                        (subu8vector-move! xfer 0 k out (fx+ meta-len out-o p))
                                        (rlp (fx+ p k)))))))
                              (reverse copies))
                            (lp-batch xs)))))))
                (lambda ()
                  (gpu-prog-free-buf! prog stage)))))))
      out)))

;; Verify `"EMKV2"` payload against live `prog`/`topo`/`expected-tokens`, allocate Private
;; GPU slab + recurrent snapshot buffers, upload via ONE Shared staging buffer (`1 CB`),
;; and guarantee `0 B` GPU leak on ANY validation failure (`Theorems T3-2c..2d`!).
;; Returns `physical-emmu-kv-bundle` on success, or `#f` fail-closed.
(def (ics-decode-and-upload-physical-emmu-kv-bundle!
       prog (topo : ics-gpu-topology) (raw : :u8vector) (expected-tokens : :list))
  (let-values (((ok? meta-len tok-len tbytes a-meta r-meta)
                (ics-parse-verified-emkv2-plan prog topo raw expected-tokens)))
    (if (not ok?)
      #f
      ;; All checks passed! Upload tensor bytes via 1 Shared staging buffer + 1 CB blit.
      (let* ((tbytes-fx (:- tbytes :fixnum))
             (stage     (gpu-prog-alloc-raw-buf! prog tbytes-fx 0))
             (abufs     '())
             (rsnaps    '())
             (blits     '())
             (ab-tot    0)
             (soff      0)
             (done?     #f))
        (if (fx< stage 0)
          #f
          (dynamic-wind
            void
            (lambda ()
              ;; Stream payload directly from `raw[meta-len..]` into Metal 3 Shared staging
              ;; via ONE bounded `<= 4 MiB` sliding buffer (`ZP-1a`, ZERO full-slab `subu8vector`!).
              (when (fx> tbytes-fx 0)
                (let* ((xlen (fxmin tbytes-fx +emkv-stream-chunk-bytes+))
                       (xfer (make-u8vector xlen 0)))
                  (let lp ((pos 0))
                    (when (fx< pos tbytes-fx)
                      (let* ((nb  (fxmin xlen (fx- tbytes-fx pos)))
                             (src (fx+ meta-len pos)))
                        (subu8vector-move! raw src (fx+ src nb) xfer 0)
                        (when (fx< (gpu-prog-write-u8! prog stage pos xfer nb) 0)
                          (error "ics-decode-and-upload: gpu-prog-write-u8! failed"))
                        (lp (fx+ pos nb)))))))
              (for-each
                (lambda (am)
                  (let* ((li   (:- (vector-ref am 0) :fixnum))
                         (kb   (:- (vector-ref am 1) :fixnum))
                         (ksnp (gpu-prog-alloc-raw-buf! prog kb 1))
                         (vsnp (gpu-prog-alloc-raw-buf! prog kb 1)))
                    (set! ab-tot (+ ab-tot (* 2 kb)))
                    (set! abufs (cons (vector li ksnp vsnp kb) abufs))
                    (set! blits (cons (vector stage soff ksnp 0 kb) blits))
                    (set! soff (fx+ soff kb))
                    (set! blits (cons (vector stage soff vsnp 0 kb) blits))
                    (set! soff (fx+ soff kb))))
                a-meta)
              (for-each
                (lambda (rm)
                  (let* ((lbid (:- (vector-ref rm 0) :fixnum))
                         (sz   (:- (vector-ref rm 1) :fixnum))
                         (sbid (gpu-prog-alloc-raw-buf! prog sz 1)))
                    (set! rsnaps (cons (vector lbid sbid sz) rsnaps))
                    (set! blits (cons (vector stage soff sbid 0 sz) blits))
                    (set! soff (fx+ soff sz))))
                r-meta)
              (unless (%submit-blit-list-1cb! prog (reverse blits))
                (error "ics-decode-and-upload: 1-CB stage->GPU blit failed"))
              (set! done? #t)
              (make-physical-emmu-kv-bundle
                (make-ics-emmu-kv-slab tok-len 0 ab-tot (reverse abufs) #f)
                (reverse rsnaps)
                tbytes
                #f))
            (lambda ()
              (gpu-prog-free-buf! prog stage)
              (unless done?
                (for-each
                  (lambda (ent)
                    (gpu-prog-free-buf! prog (:- (vector-ref ent 1) :fixnum))
                    (gpu-prog-free-buf! prog (:- (vector-ref ent 2) :fixnum)))
                  abufs)
                (for-each
                  (lambda (rs)
                    (gpu-prog-free-buf! prog (:- (vector-ref rs 1) :fixnum)))
                  rsnaps)))))))))

;; Direct-to-Live Zero-Duplicate-Snapshot mount with bounded `<= 16 MiB` transient
;; Shared staging (`0 B` persistent GPU, zero 200+ MiB wired VM compressor stalls!).
;; Validates full `"EMKV2"` header + exact tokens + shapes on CPU before touching GPU,
;; streams verified layer/recurrent payloads in bounded batches into live GPU KV+GDN,
;; and enforces `PF-1c` (`gpu-prog-invalidate-emuu-kv-from! prog 0`).
(def (ics-direct-live-mount-emkv2-transient!
       prog (topo : ics-gpu-topology) (raw : :u8vector) (expected-tokens : :list))
  (let-values (((ok? meta-len tok-len tbytes a-meta r-meta)
                (ics-parse-verified-emkv2-plan prog topo raw expected-tokens)))
    (if (not ok?)
      (values #f 0)
      (let* ((tbytes-fx (:- tbytes :fixnum))
             (layers    (ics-gpu-topology-attn-layers topo))
             ;; Build flat list of `(raw-off dst-bid dst-off byte-len)` descriptors
             (ops
              (let ((acc '()) (roff meta-len))
                (for-each
                  (lambda (am)
                    (let* ((li (:- (vector-ref am 0) :fixnum))
                           (kb (:- (vector-ref am 1) :fixnum))
                           (ly (vector-ref layers li)))
                      (let-values (((sp-st sp-len) (ics-layer-checkpoint-span ly tok-len)))
                        (using (l ly :- ics-gpu-attn-layer-info)
                          (if (eq? l.dtype 'f16)
                            (let ((dst-off (fx* sp-st l.h-kv l.head-dim 2)))
                              (set! acc (cons (vector roff l.k-bid dst-off kb) acc))
                              (set! roff (fx+ roff kb))
                              (set! acc (cons (vector roff l.v-bid dst-off kb) acc))
                              (set! roff (fx+ roff kb)))
                            (let ((hsb (fx* sp-len l.head-dim 4)) (kb0 roff) (vb0 (fx+ roff kb)))
                              (do ((h 0 (fx+ h 1))) ((fx>= h l.h-kv))
                                (let ((doff (fx* (fx+ (fx* h l.kv-cap) sp-st) l.head-dim 4))
                                      (hoff (fx* h hsb)))
                                  (set! acc (cons (vector (fx+ kb0 hoff) l.k-bid doff hsb) acc))
                                  (set! acc (cons (vector (fx+ vb0 hoff) l.v-bid doff hsb) acc))))
                              (set! roff (fx+ roff (fx* 2 kb)))))))))
                  a-meta)
                (for-each
                  (lambda (rm)
                    (let ((lbid (:- (vector-ref rm 0) :fixnum))
                          (sz   (:- (vector-ref rm 1) :fixnum)))
                      (set! acc (cons (vector roff lbid 0 sz) acc))
                      (set! roff (fx+ roff sz))))
                  r-meta)
                (reverse acc))))
        (if (or (null? ops) (fx<= tbytes-fx 0))
          (begin (gpu-prog-invalidate-emuu-kv-from! prog 0) (values #t tbytes))
          (let* ((max-nb    (let lp ((xs ops) (mx 1))
                              (if (null? xs) mx (lp (cdr xs) (fxmax mx (:- (vector-ref (car xs) 3) :fixnum))))))
                 (stage-cap (fxmin tbytes-fx (fxmax +emkv-stage-cap-bytes+ max-nb)))
                 (stage     (gpu-prog-alloc-raw-buf! prog stage-cap 0))
                 (xlen      (fxmin stage-cap +emkv-stream-chunk-bytes+))
                 (xfer      (make-u8vector xlen 0)))
            (if (fx< stage 0)
              (values #f 0)
              (dynamic-wind
                void
                (lambda ()
                  (let lp-batch ((rem ops))
                    (if (null? rem)
                      (begin (gpu-prog-invalidate-emuu-kv-from! prog 0) (values #t tbytes))
                      (let collect ((xs rem) (soff 0) (blits '()) (w-ok? #t))
                        (cond
                          ((not w-ok?) (values #f 0))
                          ((and (pair? xs)
                                (or (null? blits)
                                    (fx<= (fx+ soff (:- (vector-ref (car xs) 3) :fixnum)) stage-cap)))
                           (let* ((op   (car xs))
                                  (roff (:- (vector-ref op 0) :fixnum))
                                  (dbid (:- (vector-ref op 1) :fixnum))
                                  (doff (:- (vector-ref op 2) :fixnum))
                                  (nb   (:- (vector-ref op 3) :fixnum))
                                  (ok-w
                                   (let wlp ((p 0))
                                     (if (fx>= p nb)
                                       #t
                                       (let ((k (fxmin xlen (fx- nb p))))
                                         (subu8vector-move! raw (fx+ roff p) (fx+ roff p k) xfer 0)
                                         (if (fx< (gpu-prog-write-u8! prog stage (fx+ soff p) xfer k) 0)
                                           #f
                                           (wlp (fx+ p k))))))))
                             (collect (cdr xs) (fx+ soff nb)
                                      (cons (vector stage soff dbid doff nb) blits)
                                      ok-w)))
                          (else
                           (if (%submit-blit-list-1cb! prog (reverse blits))
                             (lp-batch xs)
                             (values #f 0))))))))
                (lambda ()
                  (gpu-prog-free-buf! prog stage))))))))))

(.def EmmuKvPhysicalSlabCodec.
  feature-name:                  'constitutional-law-model-blind-emmu-kv-slab-codec
  magic:                         "EMKV2"
  version:                       +emkv-codec-version+
  stream-chunk-bytes:            +emkv-stream-chunk-bytes+
  single-cb-staging-transfer?:   #t
  bounded-sliding-transfer?:     #t
  captures-gdn-recurrent-state?: #t
  .arch-fingerprint:             ics-topology-arch-fingerprint
  .capture-cpu-topology-spec:    ics-capture-emkv-cpu-topology-spec
  .verify-payload-cpu:           ics-verify-emkv2-payload-cpu
  .tokens-sha256:                ics-anchor-tokens-sha256-hex
  .capture-bundle!:              ics-capture-physical-emmu-kv-bundle!
  .mount-bundle!:                ics-mount-physical-emmu-kv-bundle!
  .free-bundle!:                 ics-free-physical-emmu-kv-bundle!
  .encode-bundle:                ics-encode-physical-emmu-kv-bundle
  .decode-and-upload!:           ics-decode-and-upload-physical-emmu-kv-bundle!)
