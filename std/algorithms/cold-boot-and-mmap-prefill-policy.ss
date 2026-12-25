;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; SSOT Policy for Cold-Boot Artifact Caching, Metal Zero-Copy Mmap Chunking,
;;; Lazy MSL Slicing, and Turn-1 Non-Blocking Arena Upgrades
;;; (`std/algorithms/cold-boot-and-mmap-prefill-policy.ss`).
;;;
;;; Pure leaf module (zero FFI, zero GPU/network imports) formally verified by:
;;;   - `dev/proofs/quint/cold_boot_and_mmap_prefill_spec.qnt`
;;;   - `t/conformance/cold-boot-and-mmap-prefill-itf-conformance.ss` (+ `attackReplays`)
;;;   - `dev/proofs/lean/ColdBootAndMmapPrefillSafety.lean` (kernel `BackwardSearch`
;;;     + universal theorems + `bind_code_contract`).

(export
  +metal-mmap-min-chunk-mb+
  +metal-mmap-max-chunk-mb+
  +metal-lazy-msl-slice-threshold-bytes+
  +artifact-cache-magic+
  +artifact-cache-version+
  +bg-prefetch-guard-mb+
  metal-mmap-plan-chunk-mb
  metal-mmap-readahead-enabled?
  metal-msl-should-lazy-slice?
  artifact-cache-entry-admissible?
  turn-allow-sync-arena-pack?
  bg-prefetch-should-yield?)

(def +metal-mmap-min-chunk-mb+ 64)
(def +metal-mmap-max-chunk-mb+ 256)
(def +metal-lazy-msl-slice-threshold-bytes+ 16384)
(def +artifact-cache-magic+ #x4B425045)
(def +artifact-cache-version+ 1)
(def +bg-prefetch-guard-mb+ 512)

;; Bounds Metal zero-copy `newBufferWithBytesNoCopy` chunk size to `[64..256] MiB`
;; (or `file-mb` for small files) so no single command buffer ever triggers a
;; monolithic 16 GiB all-file GPU page-fault storm.
(def (metal-mmap-plan-chunk-mb (file-mb : :fixnum) (avail-ram-mb : :fixnum)) => :fixnum
  (cond
    ((fx<= file-mb 0) 0)
    ((fx<= file-mb +metal-mmap-min-chunk-mb+) file-mb)
    ((fx< avail-ram-mb 8192) +metal-mmap-min-chunk-mb+)
    ((fx< avail-ram-mb 12288) 128)
    (else (fxmin file-mb +metal-mmap-max-chunk-mb+))))

;; Sequential NVMe kernel read-ahead MUST stay enabled for valid weight files;
;; disabling `F_RDAHEAD` turns Metal zero-copy paging into 16 KiB fault storms.
(def (metal-mmap-readahead-enabled? (file-mb : :fixnum)) => :boolean
  (fx> file-mb 0))

;; Any MSL translation unit > 16 KiB (including ~74 KiB `base_msl` and ~3 MiB
;; `batch_msl`) MUST be indexed into per-kernel lazy slices + `MTLBinaryArchive`.
(def (metal-msl-should-lazy-slice? (src-bytes : :fixnum)) => :boolean
  (fx> src-bytes +metal-lazy-msl-slice-threshold-bytes+))

;; Fail-closed validation for persistent binary `.kbpe` tokenizer snapshots and
;; deterministic MSL disk cache entries. Any header, size, mtime, checksum, or
;; profile digest mismatch rejects the cache entry and triggers clean rebuild.
(def (artifact-cache-entry-admissible? (magic : :fixnum)
                                       (version : :fixnum)
                                       (src-size : :fixnum)
                                       (src-mtime : :fixnum)
                                       (stored-size : :fixnum)
                                       (stored-mtime : :fixnum)
                                       (stored-cksum : :fixnum)
                                       (computed-cksum : :fixnum)
                                       (digest-match? : :boolean)) => :boolean
  (and (fx= magic +artifact-cache-magic+)
       (fx= version +artifact-cache-version+)
       (fx> src-size 0)
       (fx>= src-mtime 0)
       (fx= stored-size src-size)
       (fx= stored-mtime src-mtime)
       (fx= stored-cksum computed-cksum)
       digest-match?))

;; Heavy `Q4GpuWeightArena` + `PersistentMegakernel` synchronous packing (`~4.2s`)
;; is ONLY admitted during explicit off-turn warm/upgrade (`is-warm-call? = #t`
;; and `active-turns = 0`) with sufficient unified memory headroom (`>= 2*pack + floor`).
;; Live Turn-1 interactive requests MUST serve immediately via `Superstage + MIMO Flash`.
(def (turn-allow-sync-arena-pack? (is-warm-call? : :boolean)
                                  (active-turns : :fixnum)
                                  (avail-ram-mb : :fixnum)
                                  (pack-mb : :fixnum)
                                  (floor-mb : :fixnum)) => :boolean
  (and is-warm-call?
       (fx= active-turns 0)
       (fx> pack-mb 0)
       (fx>= floor-mb 0)
       (fx>= avail-ram-mb (fx+ (fx* 2 pack-mb) floor-mb))))

;; Background GGUF OS page-cache prefetch MUST yield immediately whenever any
;; interactive chat turn is in flight (`active-turns > 0`) or RAM approaches floor.
(def (bg-prefetch-should-yield? (active-turns : :fixnum)
                                (avail-ram-mb : :fixnum)
                                (floor-mb : :fixnum)) => :boolean
  (or (fx> active-turns 0)
      (fx<= avail-ram-mb (fx+ (fxmax 0 floor-mb) +bg-prefetch-guard-mb+))))
