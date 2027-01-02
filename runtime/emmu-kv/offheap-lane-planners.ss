;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0162: Zero-FFI Pure-Scheme Off-Heap Data Lane Planners, Policy Selectors,
;;; Speculative Verification Helpers, and Native `:std/crypto/digest` RFC 5869
;;; HKDF-SHA256 (`runtime/emmu-kv/offheap-lane-planners.ss`).
;;;
;;; Replaces 30 pure-logic/crypto C FFI bindings in `csrc/ffi-shm.ss` with exact
;;; bit-identical (`0-ULP`) pure Gerbil-Scheme implementations. ZERO C FFI imports!

(import :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256))

(export shm-four-domain-reclaimable-pure
        oh-hkdf-sha256-pure!
        oh-derive-session-key-pure!
        oh-hkdf-selftest-pure
        oh-select-tier-pure
        oh-par-choose-workers-pure
        mkv-should-probe-pure
        mkv-first-divergence-pure
        mkv-valid-prefix-len-pure
        bs-plan-suffix-pure!
        bs-select-best-peer-pure
        sf-make-decode-flags-pure
        sf-eligible-pure
        sf-valid-retraction-pure
        smt-choose-draft-len-pure
        smt-verify-greedy-pure
        kv-plan-sink-paging-pure!
        silicon-align-up-pure
        silicon-choose-workers-pure
        h21-compact-draft-pure!
        h21-verify-compacted-pure
        h22-select-cascade-stage-pure
        m4-partition-dual-cluster-pure!
        m4-pick-cluster-cursor-pure
        m5-bytes-nocopy-eligible-pure
        m8-triple-overlap-ns-pure
        m8-overlap-saved-ns-pure
        m10-select-active-workers-pure
        m11-staging-slot-pure
        m11-slots-disjoint-pure)

;; ============================================================================
;; 1. 4-Domain SHM Slot Reclaim Guard (H5a)
;; ============================================================================

(def (shm-four-domain-reclaimable-pure retire-epoch cpu-safe gpu-fence min-parked slot-word)
  (let ((pins (bitwise-and (arithmetic-shift slot-word -48) #x3FFF)))
    (if (and (> cpu-safe retire-epoch)
             (> gpu-fence retire-epoch)
             (> min-parked retire-epoch)
             (= pins 0))
      1
      0)))

;; ============================================================================
;; 2. Native `:std/crypto/hmac` + `:std/vector/u8vector` RFC 5869 HKDF-SHA256
;; ============================================================================

(def (oh-hkdf-sha256-pure! (salt : :u8vector) (ikm : :u8vector) (info : :u8vector)
                           (okm : :u8vector) (okm-len : :fixnum)) => :fixnum
  (if (or (fx<= okm-len 0) (fx> okm-len (fx* 255 32))
          (fx< (u8vector-length okm) okm-len))
    0
    (let* ((eff-salt (if (fx= (u8vector-length salt) 0) (make-u8vector 32 0) salt))
           (prk      (host-crypto-hmac-sha256 eff-salt ikm))
           (n-blocks (fxquotient (fx+ okm-len 31) 32))
           (ilen     (u8vector-length info)))
      (let lp ((i 1 :- :fixnum) (t-prev #f) (pos 0 :- :fixnum))
        (if (fx> i n-blocks)
          1
          (let* ((plen (if t-prev 32 0))
                 (mlen (fx+ plen ilen 1))
                 (tmp  (make-u8vector mlen 0)))
            (when t-prev (subu8vector-move! t-prev 0 32 tmp 0))
            (when (fx> ilen 0) (subu8vector-move! info 0 ilen tmp plen))
            (u8vector-set! tmp (fx+ plen ilen) (fxand i #xFF))
            (let* ((t-cur (host-crypto-hmac-sha256 prk tmp))
                   (rem   (fx- okm-len pos))
                   (take  (if (fx> rem 32) 32 rem)))
              (subu8vector-move! t-cur 0 take okm pos)
              (lp (fx+ i 1) t-cur (fx+ pos take)))))))))

(def +u64-max+ #xFFFFFFFFFFFFFFFF)

(def (oh-derive-session-key-pure! (shared-secret : :u8vector)
                                  rekey-epoch
                                  (client-did : :string)
                                  (server-did : :string)
                                  (client-nonce : :u8vector)
                                  (server-nonce : :u8vector)
                                  (out-key32 : :u8vector)) => :fixnum
  (let* ((slen-sec (u8vector-length shared-secret))
         (cbytes   (string->bytes client-did))
         (sbytes   (string->bytes server-did))
         (clen     (u8vector-length cbytes))
         (slen     (u8vector-length sbytes)))
    (if (or (fx< slen-sec 16)
            (= rekey-epoch +u64-max+)
            (fx< (u8vector-length client-nonce) 32)
            (fx< (u8vector-length server-nonce) 32)
            (fx< (u8vector-length out-key32) 32)
            (fx> clen #xFFFF)
            (fx> slen #xFFFF))
      0
      (let* ((salt (make-u8vector 64 0))
             (tag  (string->bytes "kontinuum-offheap-h8-v1"))
             (tlen (u8vector-length tag))
             (ilen (fx+ tlen 8 2 clen 2 slen))
             (info (make-u8vector ilen 0)))
        (subu8vector-move! client-nonce 0 32 salt 0)
        (subu8vector-move! server-nonce 0 32 salt 32)
        (subu8vector-move! tag 0 tlen info 0)
        (u8vector-u64-set! info tlen rekey-epoch big)
        (let ((p1 (fx+ tlen 8)))
          (u8vector-u16-set! info p1 clen big)
          (when (fx> clen 0) (subu8vector-move! cbytes 0 clen info (fx+ p1 2)))
          (let ((p2 (fx+ p1 2 clen)))
            (u8vector-u16-set! info p2 slen big)
            (when (fx> slen 0) (subu8vector-move! sbytes 0 slen info (fx+ p2 2)))))
        (oh-hkdf-sha256-pure! salt shared-secret info out-key32 32)))))

;; RFC 5869 Appendix A.1 Test Case 1 KAT
(def +rfc5869-tc1-okm+
  '#u8(#x3c #xb2 #x5f #x25 #xfa #xac #xd5 #x7a #x90 #x43 #x4f #x64
       #xd0 #x36 #x2f #x2a #x2d #x2d #x0a #x90 #xcf #x1a #x5a #x4c
       #x5d #xb0 #x2d #x56 #xec #xc4 #xc5 #xbf #x34 #x00 #x72 #x08
       #xd5 #xb8 #x87 #x18 #x58 #x65))

(def (oh-hkdf-selftest-pure) => :fixnum
  (let ((ikm  (make-u8vector 22 #x0b))
        (salt '#u8(#x00 #x01 #x02 #x03 #x04 #x05 #x06 #x07 #x08 #x09 #x0a #x0b #x0c))
        (info '#u8(#xf0 #xf1 #xf2 #xf3 #xf4 #xf5 #xf6 #xf7 #xf8 #xf9))
        (okm  (make-u8vector 42 0)))
    (if (fx= (oh-hkdf-sha256-pure! salt ikm info okm 42) 0)
      0
      (if (equal? okm +rfc5869-tc1-okm+) 1 0))))

;; ============================================================================
;; 3. 3-Tier Transport Selector & Adaptive Worker Governor (H8b / H13a)
;; ============================================================================

(def (oh-select-tier-pure (shm-ok : :fixnum) (oh-ok : :fixnum)
                          (oh-aead-ready : :fixnum) (mtls-ok : :fixnum)
                          (require-aead : :fixnum) payload-bytes slab-count) => :fixnum
  (cond
    ((not (fx= shm-ok 0)) 1)
    ((and (not (fx= oh-ok 0))
          (or (>= payload-bytes 16384) (>= slab-count 2)))
     (cond ((not (fx= oh-aead-ready 0)) 2)
           ((fx= require-aead 0) 4)
           ((not (fx= mtls-ok 0)) 3)
           (else 0)))
    ((not (fx= mtls-ok 0)) 3)
    ((and (not (fx= oh-ok 0)) (not (fx= oh-aead-ready 0))) 2)
    ((and (not (fx= oh-ok 0)) (fx= require-aead 0)) 4)
    (else 0)))

(def (oh-par-choose-workers-pure count byte-len pressure-pct max-workers)
  (cond
    ((or (< count 2) (< max-workers 2)) 1)
    ((< (* count byte-len) 1048576) 1)
    ((>= pressure-pct 80) 1)
    (else
     (let* ((cap0 (min max-workers 16))
            (cap  (if (and (>= pressure-pct 50) (> cap0 4)) 4 cap0))
            (w    (min count cap)))
       (if (< w 1) 1 w)))))

;; ============================================================================
;; 4. Bi-Temporal Causal Merkle KV-Prefix DAG Pure Helpers (H14a / H14b)
;; ============================================================================

(def (mkv-should-probe-pure prompt-tokens) => :fixnum
  (if (>= prompt-tokens 512) 1 0))

(def (mkv-hash32-eq? (a : :u8vector) (b : :u8vector) (blk : :fixnum)) => :boolean
  (let ((off (fx* blk 32)))
    (let lp ((i 0 :- :fixnum))
      (cond ((fx>= i 32) #t)
            ((fx= (u8vector-ref a (fx+ off i)) (u8vector-ref b (fx+ off i)))
             (lp (fx+ i 1)))
            (else #f)))))

(def (mkv-first-divergence-pure (a : :u8vector) (b : :u8vector) (cnt : :fixnum)) => :fixnum
  (if (or (fx<= cnt 0)
          (fx> (fx* cnt 32) (u8vector-length a))
          (fx> (fx* cnt 32) (u8vector-length b)))
    0
    (let lp ((lo 0 :- :fixnum) (hi cnt :- :fixnum))
      (if (fx>= lo hi)
        lo
        (let ((mid (fx+ lo (fxarithmetic-shift-right (fx- hi lo) 1))))
          (if (mkv-hash32-eq? a b mid)
            (lp (fx+ mid 1) hi)
            (lp lo mid)))))))

(def (mkv-valid-prefix-len-pure (kts : :u64vector) (zones : :u32vector) (cnt : :fixnum)
                                max-valid-kt dirty-zone-mask) => :fixnum
  (if (or (fx<= cnt 0)
          (fx> cnt (u64vector-length kts))
          (fx> cnt (u32vector-length zones)))
    0
    (let lp ((i 0 :- :fixnum))
      (cond
        ((fx>= i cnt) cnt)
        ((> (u64vector-ref kts i) max-valid-kt) i)
        (else
         (let ((z (u32vector-ref zones i)))
           (if (and (fx< z 64)
                    (not (= (bitwise-and dirty-zone-mask (arithmetic-shift 1 z)) 0)))
             i
             (lp (fx+ i 1)))))))))

(def (bs-plan-suffix-pure! total-blocks match-len (out2 : :u32vector)) => :fixnum
  (if (fx< (u32vector-length out2) 2)
    0
    (let ((clamped (min match-len total-blocks)))
      (u32vector-set! out2 0 clamped)
      (u32vector-set! out2 1 (- total-blocks clamped))
      1)))

(def (bs-select-best-peer-pure (n-peers : :fixnum) (live : :u8vector)
                               (retracted : :u8vector) (match-lens : :u32vector)) => :fixnum
  (if (or (fx<= n-peers 0)
          (fx< (u8vector-length live) n-peers)
          (fx< (u8vector-length retracted) n-peers)
          (fx< (u32vector-length match-lens) n-peers))
    -1
    (let lp ((i 0 :- :fixnum) (best -1 :- :fixnum) (best-m 0 :- :fixnum))
      (if (fx>= i n-peers)
        best
        (let ((elig (and (not (fx= (u8vector-ref live i) 0))
                         (fx= (u8vector-ref retracted i) 0)))
              (ml   (u32vector-ref match-lens i)))
          (if (and elig (or (fx< best 0) (fx> ml best-m)))
            (lp (fx+ i 1) i ml)
            (lp (fx+ i 1) best best-m)))))))

;; ============================================================================
;; 5. Single-Flight, Memo-Tree & Sink-Paging Pure Helpers (H17 / H19 / H20a)
;; ============================================================================

(def (sf-make-decode-flags-pure (audit-0ulp : :fixnum) (deterministic : :fixnum)
                                temp-bits16)
  (bitwise-ior (if (fx= audit-0ulp 0) 0 1)
               (if (fx= deterministic 0) 0 2)
               (arithmetic-shift (bitwise-and temp-bits16 #xFFFF) 16)))

(def (sf-eligible-pure (opaque-top : :fixnum) (deterministic : :fixnum)) => :fixnum
  (if (and (fx= opaque-top 0) (not (fx= deterministic 0))) 1 0))

(def (sf-valid-retraction-pure zone-mask fact-kt dirty-zone-mask max-valid-kt) => :fixnum
  (if (and (<= fact-kt max-valid-kt)
           (= (bitwise-and zone-mask dirty-zone-mask) 0))
    1
    0))

(def (smt-choose-draft-len-pure req-w avail (is-moe : :fixnum)
                                b-shared b-expert uniq-exp k-exp exp-accept)
  (let* ((base0 (min req-w avail))
         (base  (if (> base0 63) 63 base0)))
    (if (or (= base 0) (fx= is-moe 0))
      base
      (let ((draft-cost  (+ b-shared (* uniq-exp b-expert)))
            (serial-cost (* exp-accept (+ b-shared (* k-exp b-expert)))))
        (if (and (>= draft-cost serial-cost) (> base 4))
          4
          base)))))

(def (smt-verify-greedy-pure (draft : :u32vector) (target : :u32vector) (len : :fixnum)) => :fixnum
  (if (or (fx< len 0)
          (fx> len (u32vector-length draft))
          (fx> len (u32vector-length target)))
    0
    (let lp ((i 0 :- :fixnum))
      (cond ((fx>= i len) len)
            ((not (fx= (u32vector-ref draft i) (u32vector-ref target i))) i)
            (else (lp (fx+ i 1)))))))

(def (kv-plan-sink-paging-pure! total want-sink want-tail (audit-0ulp : :fixnum)
                                (out4 : :u32vector)) => :fixnum
  (if (fx< (u32vector-length out4) 4)
    0
    (let* ((s   (min want-sink total))
           (rem (- total s))
           (t   (min want-tail rem))
           (m   (- rem t)))
      (u32vector-set! out4 0 s)
      (if (not (fx= audit-0ulp 0))
        (begin (u32vector-set! out4 1 m) (u32vector-set! out4 2 0))
        (begin (u32vector-set! out4 1 0) (u32vector-set! out4 2 m)))
      (u32vector-set! out4 3 t)
      1)))

;; ============================================================================
;; 6. Silicon Concurrency, H21/H22 Cascade & M4/M5/M8/M10/M11 Pure Helpers
;; ============================================================================

(def (silicon-align-up-pure n align-pow2)
  (if (or (= align-pow2 0)
          (not (= (bitwise-and align-pow2 (- align-pow2 1)) 0)))
    n
    (let ((mask (- align-pow2 1)))
      (if (> n (- +u64-max+ mask))
        n
        (bitwise-and (+ n mask) (bitwise-not mask))))))

(def (silicon-choose-workers-pure (topo12 : :u64vector) lane-kind want-tasks working-bytes)
  (if (fx< (u64vector-length topo12) 12)
    1
    (let* ((tasks   (if (= want-tasks 0) 1 want-tasks))
           (p-raw   (u64vector-ref topo12 1))
           (p-cap   (if (> p-raw 0) p-raw 1))
           (e-cores (u64vector-ref topo12 2))
           (pl2-raw (u64vector-ref topo12 3))
           (l2-cap  (if (and (> pl2-raw 0) (< pl2-raw p-cap)) pl2-raw p-cap))
           (p-l2    (u64vector-ref topo12 7)))
      (cond
        ((= lane-kind 0)
         (let ((cap (if (and (> working-bytes 0)
                             (<= working-bytes p-l2)
                             (<= tasks (* l2-cap 2)))
                      l2-cap
                      p-cap)))
           (min tasks cap)))
        ((= lane-kind 1)
         (let ((e-cap (if (> e-cores 0) e-cores 1)))
           (min tasks e-cap)))
        (else
         (min tasks (+ p-cap e-cores)))))))

(def (h21-compact-draft-pure! (fv : :u32vector) (nf : :fixnum)
                              (mv : :u32vector) (nm : :fixnum)
                              (mw : :fixnum)
                              (ow : :u32vector) (meta4 : :u64vector)) => :fixnum
  (if (or (fx< (u64vector-length meta4) 4)
          (fx> nf (u32vector-length fv))
          (fx> nm (u32vector-length mv)))
    0
    (let* ((cap    (min mw 63))
           (take-f (if (fx> nf 0) (min nf cap) 0))
           (rem    (fx- cap take-f))
           (take-m (if (and (fx> nm 0) (fx> rem 0)) (min nm rem) 0))
           (wlen   (fx+ take-f take-m)))
      (if (fx> wlen (u32vector-length ow))
        0
        (let ((fmask
               (let lp ((i 0 :- :fixnum) (m 0))
                 (if (fx>= i take-f)
                   m
                   (begin
                     (u32vector-set! ow i (u32vector-ref fv i))
                     (lp (fx+ i 1)
                         (if (fx< i 63) (bitwise-ior m (arithmetic-shift 1 i)) m)))))))
          (let lp ((j 0 :- :fixnum))
            (when (fx< j take-m)
              (u32vector-set! ow (fx+ take-f j) (u32vector-ref mv j))
              (lp (fx+ j 1))))
          (u64vector-set! meta4 0 wlen)
          (u64vector-set! meta4 1 take-f)
          (u64vector-set! meta4 2 take-m)
          (u64vector-set! meta4 3 fmask)
          1)))))

(def (h21-verify-compacted-pure (wv : :u32vector) (tv : :u32vector) (len : :fixnum)) => :fixnum
  (smt-verify-greedy-pure wv tv len))

(def (h22-select-cascade-stage-pure (sf-elig : :fixnum) (sf-hit : :fixnum)
                                    memo-avail prompt-tokens peer-match-blocks
                                    victim-queue-depth) => :fixnum
  (cond
    ((and (not (fx= sf-elig 0)) (not (fx= sf-hit 0))) 1)
    ((> memo-avail 0) 2)
    ((and (>= prompt-tokens 512) (> peer-match-blocks 0)) 3)
    ((>= victim-queue-depth 2) 4)
    (else 0)))

(def (m4-partition-dual-cluster-pure! count workers cpus-per-l2 (out4 : :u32vector)) => :fixnum
  (if (fx< (u32vector-length out4) 4)
    0
    (if (= count 0)
      (begin
        (u32vector-set! out4 0 0) (u32vector-set! out4 1 0)
        (u32vector-set! out4 2 0) (u32vector-set! out4 3 0)
        1)
      (let ((l2 (if (= cpus-per-l2 0) 4 cpus-per-l2)))
        (if (<= workers l2)
          (begin
            (u32vector-set! out4 0 0) (u32vector-set! out4 1 count)
            (u32vector-set! out4 2 count) (u32vector-set! out4 3 count)
            1)
          (let* ((mid0 (quotient (* count l2) workers))
                 (mid  (if (> mid0 count) count mid0)))
            (u32vector-set! out4 0 0) (u32vector-set! out4 1 mid)
            (u32vector-set! out4 2 mid) (u32vector-set! out4 3 count)
            1))))))

(def (m4-pick-cluster-cursor-pure my-cluster c0-rem c1-rem) => :fixnum
  (let* ((home     (:- (bitwise-and my-cluster 1) :fixnum))
         (home-rem (if (fx= home 0) c0-rem c1-rem))
         (peer-rem (if (fx= home 0) c1-rem c0-rem)))
    (cond ((> home-rem 0) home)
          ((> peer-rem 0) (fx- 1 home))
          (else -1))))

(def (m5-bytes-nocopy-eligible-pure addr byte-len hw-page-bytes) => :fixnum
  (if (or (= byte-len 0)
          (= hw-page-bytes 0)
          (not (= (bitwise-and hw-page-bytes (- hw-page-bytes 1)) 0)))
    0
    (let ((mask (- hw-page-bytes 1)))
      (if (and (= (bitwise-and addr mask) 0)
               (= (bitwise-and byte-len mask) 0))
        1
        0))))

(def (m8-triple-overlap-ns-pure gpu-ns pcore-ns ecore-ns)
  (max gpu-ns (max pcore-ns ecore-ns)))

(def (m8-overlap-saved-ns-pure gpu-ns pcore-ns ecore-ns)
  (- (+ gpu-ns pcore-ns ecore-ns)
     (max gpu-ns (max pcore-ns ecore-ns))))

(def (m10-select-active-workers-pure work-units est-ns-per-unit p-cpus-per-l2 max-workers)
  (if (or (<= max-workers 1) (<= work-units 1))
    1
    (let* ((cap    (min max-workers 12))
           (l2-w0  (if (= p-cpus-per-l2 0) 4 p-cpus-per-l2))
           (l2-w   (min l2-w0 cap))
           (est-ns (* work-units est-ns-per-unit))
           (want0  (cond ((< est-ns 2000) 1)
                         ((< est-ns 40000) l2-w)
                         (else cap)))
           (want   (if (< work-units want0) work-units want0)))
      (if (= want 0) 1 want))))

(def (m11-staging-slot-pure wave-id) => :fixnum
  (:- (bitwise-and wave-id 1) :fixnum))

(def (m11-slots-disjoint-pure gpu-wave pcore-wave) => :fixnum
  (if (fx= (bitwise-and gpu-wave 1) (bitwise-and pcore-wave 1)) 0 1))
