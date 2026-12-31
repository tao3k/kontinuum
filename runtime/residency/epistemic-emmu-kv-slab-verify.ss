;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-emmu-kv-slab-verify
;;;
;;; Pure CPU `"EMKV2"` header/payload verifier, topology fingerprint, span geometry,
;;; and 1-CB GPU blit helper extracted from `epistemic-emmu-kv-slab-codec.ss`
;;; in Vyzo Gerbil Scheme style (`< 400` LOC).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops
                 hex-encode u8-slice=?)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index)

(export
  +emkv-codec-magic+
  +emkv-codec-version+
  +emkv-hdr-bytes+
  +emkv-stream-chunk-bytes+
  +emkv-stage-cap-bytes+
  (struct-out physical-emmu-kv-bundle)
  (struct-out emkv-cpu-topology-spec)
  %put-u32-le!
  %get-u32-le
  %put-u64-le!
  %get-u64-le
  %dtype->code
  %submit-blit-list-1cb!
  %recur-live-specs
  %layer-checkpoint-byte-size
  ics-submit-blit-list-1cb!
  ics-parse-verified-emkv2-plan
  ics-layer-checkpoint-span
  ics-emmu-kv-checkpoint-admissible?
  ics-capture-emkv-cpu-topology-spec
  ics-verify-emkv2-payload-cpu
  ics-topology-arch-fingerprint
  ics-anchor-tokens-sha256-hex
  ics-physical-emmu-kv-bundle-byte-size)

(def +emkv-codec-magic+        (string->bytes "EMKV2\0\0\0"))
(def +emkv-codec-version+      2)
(def +emkv-hdr-bytes+          40)
(def +emkv-stream-chunk-bytes+ 4194304)  ;; 4 MiB bounded CPU sliding transfer buffer (`ZP-1a`)
(def +emkv-stage-cap-bytes+    16777216) ;; 16 MiB bounded GPU Shared staging buffer

(defstruct physical-emmu-kv-bundle
  ((slab         : ics-emmu-kv-slab)
   (recur-snaps  : :list)     ;; list of `#(live-bid snap-bid nbytes)`
   (total-bytes  : :integer)  ;; exact GPU bytes (attention K/V + recurrent snaps)
   (freed?       : :boolean))
  transparent: #t
  final: #t)

;; Pure immutable CPU snapshot of live GPU topology for GPU-zero background worker verification (`CP-2b`).
(defstruct emkv-cpu-topology-spec
  ((arch-fp      : :fixnum)
   (has-gdn?     : :boolean)
   (topo         : ics-gpu-topology)
   (recur-sizes  : :list))    ;; list of `#(idx live-bid byte-size)`
  transparent: #t
  final: #t)

(def (%put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF))
  (void))

(def (%get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%put-u64-le! (buf : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (%put-u32-le! buf off (bitwise-and v #xFFFFFFFF))
  (%put-u32-le! buf (fx+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF))
  (void))

(def (%get-u64-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior (%get-u32-le buf off)
               (arithmetic-shift (%get-u32-le buf (fx+ off 4)) 32)))

(def (%dtype->code (dt : :symbol)) => :fixnum
  (if (eq? dt 'f16) 1 2))

(def (%submit-blit-list-1cb! prog (blits : :list)) => :boolean
  (if (null? blits)
    #t
    (let* ((nd   (length blits))
           (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
      (let lp ((xs blits) (i 0))
        (when (pair? xs)
          (let ((b (car xs)))
            (pack-gpu-blit-copy-256b!
              tape i
              (:- (vector-ref b 0) :fixnum)
              (:- (vector-ref b 2) :fixnum)
              (:- (vector-ref b 4) :fixnum)
              (:- (vector-ref b 1) :fixnum)
              (:- (vector-ref b 3) :fixnum)))
          (lp (cdr xs) (fx+ i 1))))
      (let ((tk (gpu-prog-submit-tape! prog tape nd)))
        (if (fx< tk 0)
          #f
          (let ((rc (gpu-prog-wait-ticket! prog tk)))
            (gpu-prog-release-tickets! prog)
            (fx= rc 0)))))))

(def (ics-submit-blit-list-1cb! prog (blits : :list)) => :boolean
  (%submit-blit-list-1cb! prog blits))

;; Pure CPU validation & plan extraction for Direct-to-Live 1-CB / Dual-Target 1-CB mount (`DL-1b`).
;; Returns `(values ok? meta-len tok-len tbytes a-meta r-meta)` with ZERO GPU allocations!
(def (ics-parse-verified-emkv2-plan
       prog (topo : ics-gpu-topology) (raw : :u8vector) (expected-tokens : :list))
  (let ((rlen (if (u8vector? raw) (u8vector-length raw) 0)))
    (if (fx< rlen +emkv-hdr-bytes+)
      (values #f 0 0 0 '() '())
      (let* ((ver      (%get-u32-le raw 8))
             (tok-len  (%get-u32-le raw 12))
             (n-attn   (%get-u32-le raw 16))
             (n-rec    (%get-u32-le raw 20))
             (n-toks   (%get-u32-le raw 24))
             (arch-fp  (%get-u32-le raw 28))
             (tbytes   (%get-u64-le raw 32))
             (exp-len  (length expected-tokens))
             (live-fp  (ics-topology-arch-fingerprint prog topo))
             (layers   (ics-gpu-topology-attn-layers topo))
             (rspecs   (%recur-live-specs prog))
             (has-gdn  (ics-gpu-topology-has-gdn-layers? topo))
             (meta-len (fx+ +emkv-hdr-bytes+ (fx* n-toks 4) (fx* n-attn 12) (fx* n-rec 8))))
        (if (not (and (u8-slice=? raw 0 +emkv-codec-magic+ 0 8)
                      (= ver +emkv-codec-version+)
                      (= arch-fp live-fp)
                      (= tok-len exp-len)
                      (= n-toks exp-len)
                      (= n-rec (length rspecs))
                      (or (not has-gdn) (> n-rec 0))
                      (= rlen (+ meta-len tbytes))
                      (ics-emmu-kv-checkpoint-admissible? topo tok-len)))
          (values #f 0 0 0 '() '())
          (let ((toks-ok?
                  (let lp ((xs expected-tokens) (off +emkv-hdr-bytes+))
                    (cond
                      ((null? xs) #t)
                      ((not (= (%get-u32-le raw off) (:- (car xs) :fixnum))) #f)
                      (else (lp (cdr xs) (fx+ off 4)))))))
            (if (not toks-ok?)
              (values #f 0 0 0 '() '())
              (let* ((a-off  (fx+ +emkv-hdr-bytes+ (fx* n-toks 4)))
                     (r-off  (fx+ a-off (fx* n-attn 12)))
                     (a-meta '())
                     (r-meta '())
                     (sum-b  0)
                     (ok?    #t))
                (do ((i 0 (fx+ i 1))) ((or (not ok?) (fx>= i n-attn)))
                  (let* ((o  (fx+ a-off (fx* i 12)))
                         (li (:- (%get-u32-le raw o) :fixnum))
                         (kb (:- (%get-u32-le raw (fx+ o 4)) :fixnum))
                         (dc (:- (%get-u32-le raw (fx+ o 8)) :fixnum)))
                    (if (or (fx< li 0) (fx>= li (vector-length layers)))
                      (set! ok? #f)
                      (let* ((ly (vector-ref layers li))
                             (eb (%layer-checkpoint-byte-size ly tok-len))
                             (ed (%dtype->code (ics-gpu-attn-layer-info-dtype ly))))
                        (if (not (and (fx= kb eb) (fx= dc ed)))
                          (set! ok? #f)
                          (begin
                            (set! a-meta (cons (vector li kb) a-meta))
                            (set! sum-b (+ sum-b (* 2 kb)))))))))
                (let lp ((rs rspecs) (i 0))
                  (when (and ok? (pair? rs))
                    (let* ((o    (fx+ r-off (fx* i 8)))
                           (ri   (:- (%get-u32-le raw o) :fixnum))
                           (sz   (:- (%get-u32-le raw (fx+ o 4)) :fixnum))
                           (lbid (:- (vector-ref (car rs) 1) :fixnum))
                           (esz  (:- (vector-ref (car rs) 2) :fixnum)))
                      (if (not (and (fx= ri i) (fx= sz esz)))
                        (set! ok? #f)
                        (begin
                          (set! r-meta (cons (vector lbid sz) r-meta))
                          (set! sum-b (+ sum-b sz))
                          (lp (cdr rs) (fx+ i 1)))))))
                (if (and ok? (= sum-b tbytes))
                  (values #t meta-len (:- tok-len :fixnum) tbytes (reverse a-meta) (reverse r-meta))
                  (values #f 0 0 0 '() '()))))))))))

(def (%recur-live-specs prog) => :list
  (%ensure-recur-scanned! prog)
  (let ((ents (gpu-program-recur-entries prog)))
    (let lp ((xs ents) (idx 0) (acc '())) => :list
      (if (null? xs)
        (reverse acc)
        (let* ((e   (car xs))
               (bid (:- (vector-ref e 0) :fixnum))
               (sz  (:- (gpu-prog-buf-byte-size prog bid) :fixnum)))
          (lp (cdr xs) (fx+ idx 1) (cons (vector idx bid sz) acc)))))))

;; Theorem `ZP-1c` — Exact Origin-Aligned (`src-pos = 0, dst-pos = 0`) Live Checkpoint Span.
(def (ics-layer-checkpoint-span (ly : ics-gpu-attn-layer-info) (tok-len : :fixnum))
  (using (l ly :- ics-gpu-attn-layer-info)
    (cond
      ((fx<= l.swa-win 0) (values 0 tok-len))
      ((fx<= tok-len (fx+ l.swa-win 1)) (values 0 tok-len))
      ((fx<= tok-len l.kv-cap)
       (let ((keep (fx+ l.swa-win 1)))
         (values (fx- tok-len keep) keep)))
      (else (values 0 l.kv-cap)))))

(def (%layer-checkpoint-byte-size (ly : ics-gpu-attn-layer-info) (tok-len : :fixnum)) => :fixnum
  (let-values (((_st slen) (ics-layer-checkpoint-span ly tok-len)))
    (ics-layer-emmu-kv-slab-byte-size ly slen)))

;; Origin-aligned checkpoint admissibility (`ZP-1c`).
(def (ics-emmu-kv-checkpoint-admissible? (topo : ics-gpu-topology) (tok-len : :fixnum)) => :boolean
  (if (fx<= tok-len 0)
    #f
    (let* ((layers (ics-gpu-topology-attn-layers topo))
           (nl     (vector-length layers)))
      (let lp ((i 0))
        (if (fx>= i nl)
          #t
          (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
            (if (or (fx> ly.swa-win 0) (fx<= tok-len ly.kv-cap))
              (lp (fx+ i 1))
              #f)))))))

(def (ics-capture-emkv-cpu-topology-spec prog (topo : ics-gpu-topology))
  => emkv-cpu-topology-spec
  (make-emkv-cpu-topology-spec
    (ics-topology-arch-fingerprint prog topo)
    (ics-gpu-topology-has-gdn-layers? topo)
    topo
    (%recur-live-specs prog)))

;; Pure CPU verification of `"EMKV2"` header, architecture fingerprint, exact anchor tokens,
;; attention layer sizes, and recurrent buffer sizes — ZERO Metal 3 GPU calls (`CP-2b`!).
(def (ics-verify-emkv2-payload-cpu
       (spec : emkv-cpu-topology-spec) (raw : :u8vector) (expected-tokens : :list))
  (using (sp spec :- emkv-cpu-topology-spec)
    (let ((rlen (if (u8vector? raw) (u8vector-length raw) 0)))
      (if (fx< rlen +emkv-hdr-bytes+)
        (values #f 0 0)
        (let* ((ver     (%get-u32-le raw 8))
               (tok-len (%get-u32-le raw 12))
               (n-attn  (%get-u32-le raw 16))
               (n-rec   (%get-u32-le raw 20))
               (n-toks  (%get-u32-le raw 24))
               (arch-fp (%get-u32-le raw 28))
               (tbytes  (%get-u64-le raw 32))
               (exp-len (length expected-tokens))
               (layers  (ics-gpu-topology-attn-layers sp.topo))
               (rspecs  sp.recur-sizes)
               (meta-len (fx+ +emkv-hdr-bytes+ (fx* n-toks 4) (fx* n-attn 12) (fx* n-rec 8))))
          (if (not (and (u8-slice=? raw 0 +emkv-codec-magic+ 0 8)
                        (= ver +emkv-codec-version+)
                        (= arch-fp sp.arch-fp)
                        (= tok-len exp-len)
                        (= n-toks exp-len)
                        (= n-rec (length rspecs))
                        (or (not sp.has-gdn?) (> n-rec 0))
                        (= rlen (+ meta-len tbytes))
                        (ics-emmu-kv-checkpoint-admissible? sp.topo tok-len)))
            (values #f 0 0)
            (let ((toks-ok?
                    (let lp ((xs expected-tokens) (off +emkv-hdr-bytes+))
                      (cond
                        ((null? xs) #t)
                        ((not (= (%get-u32-le raw off) (:- (car xs) :fixnum))) #f)
                        (else (lp (cdr xs) (fx+ off 4)))))))
              (if (not toks-ok?)
                (values #f 0 0)
                (let* ((a-off (fx+ +emkv-hdr-bytes+ (fx* n-toks 4)))
                       (r-off (fx+ a-off (fx* n-attn 12)))
                       (sum-b 0)
                       (ok?   #t))
                  (do ((i 0 (fx+ i 1))) ((or (not ok?) (fx>= i n-attn)))
                    (let* ((o  (fx+ a-off (fx* i 12)))
                           (li (:- (%get-u32-le raw o) :fixnum))
                           (kb (:- (%get-u32-le raw (fx+ o 4)) :fixnum))
                           (dc (:- (%get-u32-le raw (fx+ o 8)) :fixnum)))
                      (if (or (fx< li 0) (fx>= li (vector-length layers)))
                        (set! ok? #f)
                        (let* ((ly (vector-ref layers li))
                               (eb (%layer-checkpoint-byte-size ly tok-len))
                               (ed (%dtype->code (ics-gpu-attn-layer-info-dtype ly))))
                          (if (not (and (fx= kb eb) (fx= dc ed)))
                            (set! ok? #f)
                            (set! sum-b (+ sum-b (* 2 kb))))))))
                  (let lp ((rs rspecs) (i 0))
                    (when (and ok? (pair? rs))
                      (let* ((o   (fx+ r-off (fx* i 8)))
                             (ri  (:- (%get-u32-le raw o) :fixnum))
                             (sz  (:- (%get-u32-le raw (fx+ o 4)) :fixnum))
                             (esz (:- (vector-ref (car rs) 2) :fixnum)))
                        (if (not (and (fx= ri i) (fx= sz esz)))
                          (set! ok? #f)
                          (begin
                            (set! sum-b (+ sum-b sz))
                            (lp (cdr rs) (fx+ i 1)))))))
                  (if (and ok? (= sum-b tbytes))
                    (values #t (:- n-rec :fixnum) tbytes)
                    (values #f 0 0)))))))))))

;; Deterministic model-blind architecture + KV/GDN topology fingerprint (`u31` fixnum).
(def (ics-topology-arch-fingerprint prog (topo : ics-gpu-topology)) => :fixnum
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers))
         (rspecs (%recur-live-specs prog))
         (parts  (list
                   (number->string (ics-gpu-topology-n-swa-layers topo))
                   (number->string (ics-gpu-topology-swa-window topo))
                   (number->string (ics-gpu-topology-n-global-layers topo))
                   (number->string (ics-gpu-topology-n-gdn-layers topo))
                   (number->string (ics-gpu-topology-max-head-dim topo)))))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (set! parts
          (cons (string-append
                  "L" (number->string i) ":"
                  (number->string ly.h-kv) "x" (number->string ly.head-dim)
                  "x" (number->string ly.kv-cap) "x" (number->string ly.swa-win)
                  ":" (symbol->string ly.dtype))
                parts))))
    (for-each
      (lambda (rs)
        (set! parts
          (cons (string-append "R" (number->string (vector-ref rs 0)) ":" (number->string (vector-ref rs 2)))
                parts)))
      rspecs)
    (let* ((joined (let lp ((xs (reverse parts)) (acc ""))
                     (if (null? xs) acc
                       (lp (cdr xs) (if (string=? acc "") (car xs) (string-append acc "|" (car xs)))))))
           (h64    (c4-fnv1a-64-string joined)))
      (:- (bitwise-and h64 #x3FFFFFFF) :fixnum))))

(def (ics-anchor-tokens-sha256-hex (tokens : :list)) => :string
  (let* ((n   (length tokens))
         (buf (make-u8vector (fx* n 4) 0)))
    (let lp ((xs tokens) (i 0))
      (when (pair? xs)
        (%put-u32-le! buf (fx* i 4) (:- (car xs) :fixnum))
        (lp (cdr xs) (fx+ i 1))))
    (hex-encode (host-crypto-sha256 buf))))

;; Exact GPU byte footprint (attention K/V via `ZP-1c` SWA-tail bound + all GDN/Conv recurrent buffers).
(def (ics-physical-emmu-kv-bundle-byte-size prog (topo : ics-gpu-topology) (tok-len : :fixnum)) => :integer
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers))
         (seen   (make-hash-table))
         (sum    0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (unless (hash-key? seen ly.k-bid)
          (hash-put! seen ly.k-bid #t)
          (set! sum (+ sum (* 2 (%layer-checkpoint-byte-size ly tok-len)))))))
    (for-each
      (lambda (rs) (set! sum (+ sum (:- (vector-ref rs 2) :fixnum))))
      (%recur-live-specs prog))
    sum))
