;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Architecture Extensible Byzantine Epistemic Federation Kernel
;;; (`std/algorithms/epistemic-federation.ss`, `01.10 / 01.12 / 01.19 / 01.23`).
;;;
;;; Open, cardinality-free algebraic envelope federation over the `32 MiB`
;;; Universal Staging Ring:
;;;   1. Exact `64-byte` cache-line wire codec (`fed-encode-envelope-into!`,
;;;      `fed-decode-envelope-header`) across the `32 MiB` 4-bucket staging ring
;;;      (`B0=4 KiB`, `B1=64 KiB`, `B2=1 MiB`, `B3=8 MiB`, `512B`-aligned,
;;;      `10-QP` TB5 ceiling) with zero hot-path bignum allocation;
;;;   2. Open extensible envelope-sort dispatch (`fed-register-envelope-sort!`,
;;;      `fed-envelope-sort-registered?`): ships with canonical `'universal`
;;;      (`E_univ` model/vocab-agnostic AST/Lemma cartridges) and `'isomorphic`
;;;      (`E_iso` weight-Merkle-locked $\Sigma_c^{(4)}$ cut slabs), while allowing
;;;      downstream modules to register arbitrary future sorts (e.g., spectral
;;;      Gramian summaries, distilled `SkillCartridge` deltas, proof objects)
;;;      under the exact same Zero-Trust firewall without architectural lock-in;
;;;   3. Zero-Trust Byzantine ingress firewall: keyed MAC, monotonic per-peer
;;;      replay fence, saturated 60-bit multi-hop tropical risk-semiring
;;;      conservation (`<= 105 mnats`), staked negative-EV Sybil deterrence,
;;;      three-zone `Tier-C` cross-silicon adjudication (`0` honest false slash),
;;;      and `Tier-0` zero-GPU-wave verified mount with live `FormalProofKernelCap.`
;;;      (`attestDigest` + `closePending`);
;;;   4. Idempotent `UC -> IP` escape deflection & `Bucket-3` Ping-Pong
;;;      `SIGKILL` hot-takeover (`< 16` tail tokens).
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 staging-bucket-capacity-bytes
                 ping-pong-takeover-next-slot
                 ping-pong-takeover-next-generation)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest))

(export
  ;; Wire & staging-ring layout constants
  +fed-env-magic+
  +fed-abi-version+
  +fed-env-hdr-bytes+
  +fed-sort-universal+
  +fed-sort-isomorphic+
  +fed-kind-utf8-ast-lemma+
  +fed-kind-raw-token-kv+
  +fed-kind-sigma-cut+
  +fed-tau-cert-mnats+
  +fed-default-eps-hw-milli+
  +fed-max-uc-qps+
  +fed-max-tail-recompute-toks+
  +fed-top-risk-mnats+
  +fed-full-obligation-mask+
  +fed-obligation-dep-masks+
  +fed-arena-total-bytes+
  +fed-arena-ctrl-bytes+
  +fed-bucket-zero-base+
  +fed-bucket-one-base+
  +fed-bucket-two-base+
  +fed-bucket-three-base+
  +fed-escape-base+
  ;; Structs
  (struct-out fed-envelope-hdr)
  (struct-out fed-peer-identity)
  (struct-out fed-ingress-verdict)
  (struct-out fed-firewall-state)
  ;; Arena & scaling helpers
  fed-bucket-slot-count
  fed-bucket-base-offset
  fed-arena-slot-offset
  fed-hub-codec-scaling-dominates?
  fed-compose-tropical-risk
  fed-sybil-deterred?
  fed-route-cross-arch-capsule
  ;; Zero-allocation 64B wire codec
  fed-compute-keyed-mac-lo
  fed-encode-envelope-into!
  fed-decode-envelope-header
  ;; Open extensible sort registration & Byzantine ingress firewall
  fed-firewall-create
  fed-register-envelope-sort!
  fed-envelope-sort-registered?
  fed-registered-envelope-sorts
  fed-firewall-high-water-seq
  fed-firewall-admit-frame!
  fed-deflect-uc-to-ip-escape!
  fed-plan-sigkill-takeover
  fed-firewall-commit-pingpong-slot!
  fed-firewall-stats
  EpistemicFederationEngine.)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Wire, Arena & Protocol Constants ───────────────────────────────────

(def +fed-env-magic+               #x4544564D) ; 'EDVM'
(def +fed-abi-version+             1)
(def +fed-env-hdr-bytes+           64)
(def +fed-sort-universal+          1)
(def +fed-sort-isomorphic+         2)
(def +fed-kind-utf8-ast-lemma+     1)
(def +fed-kind-raw-token-kv+       2)
(def +fed-kind-sigma-cut+          3)
(def +fed-tau-cert-mnats+          105)
(def +fed-default-eps-hw-milli+    15)
(def +fed-max-uc-qps+              10)
(def +fed-max-tail-recompute-toks+ 15)
(def +fed-top-risk-mnats+          #x0FFFFFFFFFFFFFFF) ; 60-bit saturation top
(def +fed-full-obligation-mask+    #b1111)
(def +fed-obligation-dep-masks+    '(#b0001 #b0010 #b0100 #b1000))

;; Exact 32 MiB partition matching `kont_interconnect_actuator.h` & CBMC proof:
;;   [0..1M) ctrl | [1M..2M) 256*4K B0 | [2M..6M) 64*64K B1 |
;;   [6M..14M) 8*1M B2 | [14M..30M) 2*8M B3 | [30M..32M) 2M IP-escape reserve.
(def +fed-arena-total-bytes+       33554432)
(def +fed-arena-ctrl-bytes+        1048576)
(def +fed-bucket-zero-base+        1048576)
(def +fed-bucket-one-base+         2097152)
(def +fed-bucket-two-base+         6291456)
(def +fed-bucket-three-base+       14680064)
(def +fed-escape-base+             31457280)

;; ── 2. Core Data Structures ───────────────────────────────────────────────

(defstruct fed-envelope-hdr
  ((magic             : :fixnum)
   (abi-version       : :fixnum)
   (envelope-sort     : :fixnum)
   (bucket-id         : :fixnum)
   (payload-kind      : :fixnum)
   (payload-bytes     : :fixnum)
   (weight-merkle-lo  : :integer)
   (layout-digest-u32 : :fixnum)
   (vocab-digest-u32  : :fixnum)
   (seq-generation    : :integer)
   (risk-lcb-mnats    : :fixnum)
   (has-tier0-ascent? : :boolean)
   (mac-valid?        : :boolean)
   (flags             : :fixnum)
   (keyed-mac-tag-lo  : :integer)
   (lineage-cone-mask : :integer))
  final: #t)

(defstruct fed-peer-identity
  ((peer-id           : :symbol)
   (model-family      : :symbol)
   (hidden-dim        : :fixnum)
   (vocab-digest-u32  : :fixnum)
   (weight-merkle-lo  : :integer)
   (layout-digest-u32 : :fixnum)
   (stake-bond        : :fixnum))
  final: #t)

(defstruct fed-ingress-verdict
  ((verdict          : :symbol)
   (mounted?         : :boolean)
   (gpu-waves        : :fixnum)
   (slashed-bond     : :fixnum)
   (effective-risk   : :integer)
   (cert-mask        : :fixnum)
   (attested-digest  : :t))
  final: #t)

(defstruct %fed-sort-entry
  ((sort-id   : :fixnum)
   (sort-name : :symbol)
   (admit-fn  : :procedure))
  final: #t)

(defstruct fed-firewall-state
  ((local-merkle        : :integer)
   (local-layout        : :fixnum)
   (local-vocab         : :fixnum)
   (shared-key-lo       : :fixnum)
   (tau-cert-mnats      : :fixnum)
   (eps-hw-milli        : :fixnum)
   (total-weight        : :fixnum)
   (catch-weight        : :fixnum)
   (reward              : :fixnum)
   (cert-mask-af        : AtomicFxBox)
   (pingpong-slot-af    : AtomicFxBox)
   (pingpong-gen-af     : AtomicFxBox)
   (high-water-ht       : :t) ; eq hash: peer-id -> last accepted seq-generation
   (escape-dedup-ht     : :t) ; eq hash: peer-id -> last deflected seq-generation
   (sort-registry-ht    : :t) ; eqv hash: sort-id (fixnum) -> %fed-sort-entry
   (admitted-zero-gpu   : AtomicFxBox)
   (tie-reanchor-count  : AtomicFxBox)
   (dropped-count       : AtomicFxBox)
   (slashed-count       : AtomicFxBox)
   (uc-deflected-count  : AtomicFxBox))
  final: #t)

;; ── 3. Arena Partition, Scaling & Tropical Risk Helpers ───────────────────

(def (fed-bucket-slot-count (bucket-id : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-id 0) 256)
    ((fx= bucket-id 1) 64)
    ((fx= bucket-id 2) 8)
    ((fx= bucket-id 3) 2)
    (else 0)))

(def (fed-bucket-base-offset (bucket-id : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-id 0) +fed-bucket-zero-base+)
    ((fx= bucket-id 1) +fed-bucket-one-base+)
    ((fx= bucket-id 2) +fed-bucket-two-base+)
    ((fx= bucket-id 3) +fed-bucket-three-base+)
    (else +fed-arena-total-bytes+)))

;; Computes exact 512B-aligned arena offset for `(bucket-id, slot-idx)`,
;; enforcing `64B` header fit and the `10-QP` TB5 ceiling on UC lanes.
;; Returns `-1` on any bounds or QP violation.
(def (fed-arena-slot-offset
       (bucket-id : :fixnum)
       (slot-idx : :fixnum)
       (payload-bytes : :fixnum)
       (peer-slot : :fixnum)
       (ip-escape? : :boolean)) => :fixnum
  (if (or (fx< bucket-id 0) (fx> bucket-id 3)
          (fx< slot-idx 0) (fx< payload-bytes 0) (fx< peer-slot 0))
    -1
    (let ((cap (staging-bucket-capacity-bytes bucket-id))
          (cnt (fed-bucket-slot-count bucket-id)))
      (if (or (fx>= slot-idx cnt)
              (fx> payload-bytes (fx- cap +fed-env-hdr-bytes+))
              (and (not ip-escape?) (fx>= peer-slot +fed-max-uc-qps+)))
        -1
        (let ((off (fx+ (fed-bucket-base-offset bucket-id) (fx* slot-idx cap))))
          (if (or (fx< off +fed-arena-ctrl-bytes+)
                  (fx> (fx+ off cap) +fed-escape-base+)
                  (not (fx= (fxand off 511) 0)))
            -1
            off))))))

;; Verifies `2M < M(M-1)` hub-codec scaling dominance across `M >= 4` heterogeneous families.
(def (fed-hub-codec-scaling-dominates? (model-family-count : :fixnum)) => :boolean
  (and (fx>= model-family-count 4)
       (fx< (fx* 2 model-family-count)
            (fx* model-family-count (fx- model-family-count 1)))))

;; Saturated 60-bit multi-hop tropical risk-semiring composition.
(def (fed-compose-tropical-risk
       (imported-mnats : :integer)
       (local-step-mnats : :integer)
       (cross-silicon-penalty-mnats : :integer)) => :integer
  (let ((s (+ (max 0 imported-mnats)
              (max 0 local-step-mnats)
              (max 0 cross-silicon-penalty-mnats))))
    (if (> s +fed-top-risk-mnats+) +fed-top-risk-mnats+ s)))

;; Division-free negative-EV Sybil deterrence predicate:
;; `(total_w - catch_w) * reward < catch_w * stake_bond`.
(def (fed-sybil-deterred?
       (total-weight : :fixnum)
       (catch-weight : :fixnum)
       (reward : :fixnum)
       (stake-bond : :fixnum)) => :boolean
  (and (fx>= total-weight 0)
       (fx>= catch-weight 0)
       (fx<= catch-weight total-weight)
       (fx>= reward 0)
       (fx>= stake-bond 0)
       (< (* (- total-weight catch-weight) reward)
          (* catch-weight stake-bond))))

;; Hidden-dimension-invariant cross-architecture capsule router:
;;   - Fails closed if `not ascent-ok?` or `risk-mnats > tau-cert-mnats`;
;;   - Same `vocab-digest` & `<= 4032 B` -> `'bucket0-token-tree-graft` (any `hidden-dim`);
;;   - Different `vocab-digest` & `<= 65472 B` -> `'bucket1-canonical-ast-lemma`;
;;   - Otherwise `'rejected-fail-closed`.
(def (fed-route-cross-arch-capsule
       (sender : fed-peer-identity)
       (local : fed-peer-identity)
       (payload-bytes : :fixnum)
       (risk-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (ascent-ok? : :boolean)) => :symbol
  (let ((same-vocab? (fx= (fed-peer-identity-vocab-digest-u32 sender)
                          (fed-peer-identity-vocab-digest-u32 local))))
    (cond
      ((or (not ascent-ok?)
           (fx< payload-bytes 0)
           (fx< risk-mnats 0)
           (fx> risk-mnats tau-cert-mnats))
       'rejected-fail-closed)
      ((and same-vocab? (fx<= payload-bytes 4032))
       'bucket0-token-tree-graft)
      ((and (not same-vocab?) (fx<= payload-bytes 65472))
       'bucket1-canonical-ast-lemma)
      (else 'rejected-fail-closed))))

;; ── 4. Zero-Allocation 64B Wire Header Codec & Keyed Fixnum MAC ───────────

(def (%put-u16-le! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (let () (declare (not safe))
    (##u8vector-set! u off (##fxand v #xFF))
    (##u8vector-set! u (##fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF)))
  (void))

(def (%ref-u16-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (##fxior (##u8vector-ref u off)
             (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ off 1)) 8))))

(def (%put-u32-le! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (let () (declare (not safe))
    (##u8vector-set! u off (##fxand v #xFF))
    (##u8vector-set! u (##fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF))
    (##u8vector-set! u (##fx+ off 2) (##fxand (##fxarithmetic-shift-right v 16) #xFF))
    (##u8vector-set! u (##fx+ off 3) (##fxand (##fxarithmetic-shift-right v 24) #xFF)))
  (void))

(def (%ref-u32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (##fxior (##u8vector-ref u off)
             (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ off 1)) 8)
             (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ off 2)) 16)
             (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ off 3)) 24))))

(def (%put-u64-le! (u : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (if (and (fixnum? v) (fx>= v 0))
    (begin
      (%put-u32-le! u off (fxand v #xFFFFFFFF))
      (%put-u32-le! u (fx+ off 4) (fxand (fxarithmetic-shift-right v 32) #xFFFFFFFF)))
    (let ((lo (bitwise-and v #xFFFFFFFF))
          (hi (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))
      (%put-u32-le! u off (:- lo :fixnum))
      (%put-u32-le! u (fx+ off 4) (:- hi :fixnum))))
  (void))

(def (%ref-u64-le (u : :u8vector) (off : :fixnum)) => :integer
  (let ((lo (%ref-u32-le u off))
        (hi (%ref-u32-le u (fx+ off 4))))
    (if (fx<= hi #x1FFFFFFF)
      (fxior (fxarithmetic-shift-left hi 32) lo)
      (bitwise-ior (arithmetic-shift hi 32) lo))))

;; 56-bit unboxed-fixnum keyed dual-lane MAC covering header[0..48), header[56..64),
;; and payload[0..payload-bytes) with ZERO bignum or heap allocation.
;; Note: `#xFFFFFFFF * #x01000193 < 2^57 < 2^60 - 1` (safe in 64-bit Gambit fixnums).
(def (fed-compute-keyed-mac-lo
       (buf : :u8vector)
       (hdr-off : :fixnum)
       (payload-bytes : :fixnum)
       (key-lo : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (let* ((k0  (##fxand key-lo #xFFFFFFFF))
           (k1  (##fxand (##fxarithmetic-shift-right key-lo 24) #xFFFFFFFF))
           (h0  (##fxxor #x811C9DC5 k0))
           (h1  (##fxxor #x9E3779B9 k1))
           (mix-u32
             (lambda (a b w)
               (let* ((na (##fxand (##fx* (##fxxor a w) #x01000193) #xFFFFFFFF))
                      (nb (##fxand (##fx* (##fxxor b (##fxior (##fxarithmetic-shift-right w 13)
                                                              (##fxand (##fxarithmetic-shift-left w 19) #xFFFFFFFF)))
                                          #x01000193)
                                   #xFFFFFFFF)))
                 (values (##fxxor na (##fxarithmetic-shift-right nb 11))
                         (##fxxor nb (##fxarithmetic-shift-right na 7)))))))
      (let lp-h ((p 0) (a h0) (b h1))
        (if (##fx>= p 48)
          (let-values (((a1 b1) (mix-u32 a b (%ref-u32-le buf (##fx+ hdr-off 56)))))
            (let-values (((a2 b2) (mix-u32 a1 b1 (%ref-u32-le buf (##fx+ hdr-off 60)))))
              (let* ((pbase (##fx+ hdr-off +fed-env-hdr-bytes+))
                     (full4 (##fxand payload-bytes -4))
                     (pend4 (##fx+ pbase full4))
                     (pend  (##fx+ pbase payload-bytes)))
                (let lp-p ((q pbase) (aa a2) (bb b2))
                  (if (##fx< q pend4)
                    (let-values (((na nb) (mix-u32 aa bb (%ref-u32-le buf q))))
                      (lp-p (##fx+ q 4) na nb))
                    (let lp-t ((t q) (aa aa) (bb bb))
                      (if (##fx< t pend)
                        (let-values (((na nb) (mix-u32 aa bb (##u8vector-ref buf t))))
                          (lp-t (##fx+ t 1) na nb))
                        (let-values (((fa fb) (mix-u32 aa bb (##fxxor payload-bytes k0))))
                          (##fxior (##fxarithmetic-shift-left (##fxand fb #xFFFFFF) 32)
                                   fa)))))))))
          (let* ((w0 (%ref-u32-le buf (##fx+ hdr-off p)))
                 (w  (if (##fx= p 44) (##fxand w0 #xFFFF00FF) w0)))
            (let-values (((na nb) (mix-u32 a b w)))
              (lp-h (##fx+ p 4) na nb))))))))

;; Encodes a `64B` wire header + payload in-place into `dst` at `dst-off` and stamps
;; the computed keyed MAC at bytes `48..55`. Returns total frame bytes (`64 + payload-len`),
;; or `-1` if bounds or bucket capacity fail.
(def (fed-encode-envelope-into!
       (dst : :u8vector)
       (dst-off : :fixnum)
       (hdr : fed-envelope-hdr)
       (payload : :u8vector)
       (payload-off : :fixnum)
       (payload-len : :fixnum)
       (key-lo : :fixnum)) => :fixnum
  (let* ((bid   (fed-envelope-hdr-bucket-id hdr))
         (cap   (staging-bucket-capacity-bytes bid))
         (total (fx+ +fed-env-hdr-bytes+ payload-len)))
    (if (or (fx< dst-off 0) (fx< payload-off 0) (fx< payload-len 0)
            (fx<= cap +fed-env-hdr-bytes+)
            (fx> total cap)
            (fx> (fx+ dst-off total) (u8vector-length dst))
            (fx> (fx+ payload-off payload-len) (u8vector-length payload)))
      -1
      (begin
        (%put-u32-le! dst dst-off (fed-envelope-hdr-magic hdr))
        (%put-u16-le! dst (fx+ dst-off 4) (fed-envelope-hdr-abi-version hdr))
        (u8vector-set! dst (fx+ dst-off 6) (fxand (fed-envelope-hdr-envelope-sort hdr) #xFF))
        (u8vector-set! dst (fx+ dst-off 7) (fxand bid #xFF))
        (%put-u32-le! dst (fx+ dst-off 8) (fed-envelope-hdr-payload-kind hdr))
        (%put-u32-le! dst (fx+ dst-off 12) payload-len)
        (%put-u64-le! dst (fx+ dst-off 16) (fed-envelope-hdr-weight-merkle-lo hdr))
        (%put-u32-le! dst (fx+ dst-off 24) (fed-envelope-hdr-layout-digest-u32 hdr))
        (%put-u32-le! dst (fx+ dst-off 28) (fed-envelope-hdr-vocab-digest-u32 hdr))
        (%put-u64-le! dst (fx+ dst-off 32) (fed-envelope-hdr-seq-generation hdr))
        (%put-u32-le! dst (fx+ dst-off 40) (fed-envelope-hdr-risk-lcb-mnats hdr))
        (u8vector-set! dst (fx+ dst-off 44) (if (fed-envelope-hdr-has-tier0-ascent? hdr) 1 0))
        (u8vector-set! dst (fx+ dst-off 45) 1)
        (%put-u16-le! dst (fx+ dst-off 46) (fed-envelope-hdr-flags hdr))
        (%put-u64-le! dst (fx+ dst-off 56) (fed-envelope-hdr-lineage-cone-mask hdr))
        (when (fx> payload-len 0)
          (subu8vector-move! payload payload-off (fx+ payload-off payload-len)
                             dst (fx+ dst-off +fed-env-hdr-bytes+)))
        (let ((mac (fed-compute-keyed-mac-lo dst dst-off payload-len key-lo)))
          (%put-u64-le! dst (fx+ dst-off 48) mac)
          total)))))

;; Decodes a `64B` header at `src-off` and verifies its keyed MAC over `[0..64 + payload-bytes)`.
;; Returns `#f` if the buffer is too short for `64B` + declared `payload-bytes`.
(def (fed-decode-envelope-header
       (src : :u8vector)
       (src-off : :fixnum)
       (frame-len : :fixnum)
       (key-lo : :fixnum))
  (if (or (fx< src-off 0)
          (fx< frame-len +fed-env-hdr-bytes+)
          (fx> (fx+ src-off frame-len) (u8vector-length src)))
    #f
    (let* ((magic    (%ref-u32-le src src-off))
           (abi      (%ref-u16-le src (fx+ src-off 4)))
           (esort    (u8vector-ref src (fx+ src-off 6)))
           (bid      (u8vector-ref src (fx+ src-off 7)))
           (pkind    (%ref-u32-le src (fx+ src-off 8)))
           (plen     (%ref-u32-le src (fx+ src-off 12)))
           (wmerkle  (%ref-u64-le src (fx+ src-off 16)))
           (layout   (%ref-u32-le src (fx+ src-off 24)))
           (vocab    (%ref-u32-le src (fx+ src-off 28)))
           (seq-gen  (%ref-u64-le src (fx+ src-off 32)))
           (risk     (%ref-u32-le src (fx+ src-off 40)))
           (tier0?   (not (fx= (u8vector-ref src (fx+ src-off 44)) 0)))
           (flags    (%ref-u16-le src (fx+ src-off 46)))
           (wire-mac (%ref-u64-le src (fx+ src-off 48)))
           (cone-msk (%ref-u64-le src (fx+ src-off 56))))
      (if (or (fx< plen 0) (fx> (fx+ +fed-env-hdr-bytes+ plen) frame-len))
        #f
        (let* ((calc-mac (fed-compute-keyed-mac-lo src src-off plen key-lo))
               (mac-ok?  (and (fx= magic +fed-env-magic+) (= wire-mac calc-mac))))
          (make-fed-envelope-hdr
            magic abi esort bid pkind plen wmerkle layout vocab seq-gen
            risk tier0? mac-ok? flags wire-mac cone-msk))))))

;; ── 5. Open Extensible Sort Registry & Zero-Trust Byzantine Firewall ──────

(def (%fed-attest-and-recertify
       (fw : fed-firewall-state)
       (attest-str : :string)
       (touched-mask : :fixnum)
       (recertified-mask : :fixnum))
  (let ((prev-cert (atomic-fxbox-ref (fed-firewall-state-cert-mask-af fw) (memory-order acquire))))
    (if (active-formal-proof-kernel-capability)
      (let* ((digest   (formal-proof-kernel-attest-digest attest-str))
             (pend     (formal-proof-kernel-pending-mask +fed-obligation-dep-masks+ touched-mask))
             (new-cert (formal-proof-kernel-close-pending-mask
                         prev-cert +fed-full-obligation-mask+ pend recertified-mask)))
        (when (and (fixnum? new-cert) (fx= new-cert +fed-full-obligation-mask+))
          (atomic-fxbox-set! (fed-firewall-state-cert-mask-af fw) new-cert (memory-order release)))
        (values (and (string? digest) (fx> (string-length digest) 0))
                (if (fixnum? new-cert) new-cert 0)
                digest))
      (values #f 0 #f))))

(def (%fed-canonical-attest-string (hdr : fed-envelope-hdr) (src : :u8vector) (src-off : :fixnum)) => :string
  (let ((plen (fed-envelope-hdr-payload-bytes hdr)))
    (if (and (fx= (fed-envelope-hdr-envelope-sort hdr) +fed-sort-universal+)
             (fx= (fed-envelope-hdr-payload-kind hdr) +fed-kind-utf8-ast-lemma+)
             (fx> plen 0)
             (fx<= plen 4096))
      (string-append
        "univ:" (number->string (fed-envelope-hdr-seq-generation hdr))
        ":" (number->string (fed-envelope-hdr-keyed-mac-tag-lo hdr))
        ":" (utf8->string (subu8vector src (fx+ src-off +fed-env-hdr-bytes+)
                                       (fx+ src-off +fed-env-hdr-bytes+ plen))))
      (string-append
        "hdr:" (number->string (fed-envelope-hdr-envelope-sort hdr))
        ":" (number->string (fed-envelope-hdr-bucket-id hdr))
        ":" (number->string (fed-envelope-hdr-weight-merkle-lo hdr))
        ":" (number->string (fed-envelope-hdr-layout-digest-u32 hdr))
        ":" (number->string (fed-envelope-hdr-seq-generation hdr))
        ":" (number->string (fed-envelope-hdr-keyed-mac-tag-lo hdr))))))

;; Built-in verifier for `'universal` (`E_univ`) cross-architecture envelopes.
(def (%fed-admit-universal-sort
       (fw : fed-firewall-state) (peer-id : :symbol) (hdr : fed-envelope-hdr)
       (src : :u8vector) (src-off : :fixnum) (eff-r : :integer)
       (stake-bond : :fixnum) (ascent-ok? : :boolean)
       (observed-diff-milli : :fixnum) (margin-milli : :fixnum)
       (recertified-mask : :fixnum) drop! slash!)
  (let ((pkind (fed-envelope-hdr-payload-kind hdr))
        (seq   (fed-envelope-hdr-seq-generation hdr))
        (band  (fx* 2 (fed-firewall-state-eps-hw-milli fw))))
    (cond
      ((and (fx= pkind +fed-kind-raw-token-kv+)
            (not (fx= (fed-envelope-hdr-vocab-digest-u32 hdr)
                      (fed-firewall-state-local-vocab fw))))
       (drop! eff-r))
      ((and (not (fx= pkind +fed-kind-utf8-ast-lemma+))
            (not (fx= pkind +fed-kind-raw-token-kv+)))
       (drop! eff-r))
      ((fed-envelope-hdr-has-tier0-ascent? hdr)
       (if (not ascent-ok?)
         (slash! eff-r)
         (let-values (((dig-ok? cert-mask digest)
                       (%fed-attest-and-recertify
                         fw (%fed-canonical-attest-string hdr src src-off)
                         #b0100 recertified-mask)))
           (if (and dig-ok? (fx= cert-mask +fed-full-obligation-mask+))
             (begin
               (hash-put! (fed-firewall-state-high-water-ht fw) peer-id seq)
               (atomic-fxbox-fetch-add! (fed-firewall-state-admitted-zero-gpu fw) 1 (memory-order relaxed))
               (make-fed-ingress-verdict 'mount-tier0-zero-gpu #t 0 0 eff-r cert-mask digest))
             (slash! eff-r)))))
      ((fx> observed-diff-milli band)
       (slash! eff-r))
      ((fx> margin-milli band)
       (let-values (((dig-ok? cert-mask digest)
                     (%fed-attest-and-recertify
                       fw (%fed-canonical-attest-string hdr src src-off)
                       #b0100 recertified-mask)))
         (if (and dig-ok? (fx= cert-mask +fed-full-obligation-mask+))
           (begin
             (hash-put! (fed-firewall-state-high-water-ht fw) peer-id seq)
             (atomic-fxbox-fetch-add! (fed-firewall-state-admitted-zero-gpu fw) 1 (memory-order relaxed))
             (make-fed-ingress-verdict 'mount-tier0-zero-gpu #t 0 0 eff-r cert-mask digest))
           (drop! eff-r))))
      (else
       (hash-put! (fed-firewall-state-high-water-ht fw) peer-id seq)
       (atomic-fxbox-fetch-add! (fed-firewall-state-tie-reanchor-count fw) 1 (memory-order relaxed))
       (make-fed-ingress-verdict 'tie-reanchor-one-wave #f 1 0 eff-r 0 #f)))))

;; Built-in verifier for `'isomorphic` (`E_iso`) weight-Merkle-locked cut slabs.
(def (%fed-admit-isomorphic-sort
       (fw : fed-firewall-state) (peer-id : :symbol) (hdr : fed-envelope-hdr)
       (src : :u8vector) (src-off : :fixnum) (eff-r : :integer)
       _stake-bond _ascent-ok? _observed-diff-milli _margin-milli
       (recertified-mask : :fixnum) drop! _slash!)
  (let ((pkind (fed-envelope-hdr-payload-kind hdr))
        (seq   (fed-envelope-hdr-seq-generation hdr)))
    (if (or (not (fx= pkind +fed-kind-sigma-cut+))
            (not (= (fed-envelope-hdr-weight-merkle-lo hdr)
                    (fed-firewall-state-local-merkle fw)))
            (not (fx= (fed-envelope-hdr-layout-digest-u32 hdr)
                      (fed-firewall-state-local-layout fw))))
      (drop! eff-r)
      (let-values (((dig-ok? cert-mask digest)
                    (%fed-attest-and-recertify
                      fw (%fed-canonical-attest-string hdr src src-off)
                      #b1000 recertified-mask)))
        (if (and dig-ok? (fx= cert-mask +fed-full-obligation-mask+))
          (begin
            (hash-put! (fed-firewall-state-high-water-ht fw) peer-id seq)
            (atomic-fxbox-fetch-add! (fed-firewall-state-admitted-zero-gpu fw) 1 (memory-order relaxed))
            (make-fed-ingress-verdict 'mount-tier0-zero-gpu #t 0 0 eff-r cert-mask digest))
          (drop! eff-r))))))

;; Registers an open envelope-sort policy on `fw`:
;; `verifier-fn` has signature `(fw hdr src src-off eff-r ascent-ok? observed-diff margin)`
;; returning `#t` to admit via live `FormalProofKernelCap.` recertification, `'slash` to slash,
;; or `#f` to drop fail-closed.
(def (fed-register-envelope-sort!
       (fw : fed-firewall-state)
       (sort-id : :fixnum)
       (sort-name : :symbol)
       (verifier-fn : :procedure)) => :void
  (unless (and (fx> sort-id 0) (fx<= sort-id 255))
    (error "fed-register-envelope-sort!: sort-id must be in 1..255" sort-id))
  (let ((admit-fn
          (lambda (fw-st peer-id hdr src src-off eff-r _bond ascent-ok? obs-diff mrg recert-mask drop! slash!)
            (let ((res (verifier-fn fw-st hdr src src-off eff-r ascent-ok? obs-diff mrg)))
              (cond
                ((eq? res 'slash) (slash! eff-r))
                ((not res)        (drop! eff-r))
                (else
                 (let-values (((dig-ok? cert-mask digest)
                               (%fed-attest-and-recertify
                                 fw-st (%fed-canonical-attest-string hdr src src-off)
                                 #b0100 recert-mask)))
                   (if (and dig-ok? (fx= cert-mask +fed-full-obligation-mask+))
                     (begin
                       (hash-put! (fed-firewall-state-high-water-ht fw-st)
                                  peer-id (fed-envelope-hdr-seq-generation hdr))
                       (atomic-fxbox-fetch-add! (fed-firewall-state-admitted-zero-gpu fw-st) 1 (memory-order relaxed))
                       (make-fed-ingress-verdict 'mount-tier0-zero-gpu #t 0 0 eff-r cert-mask digest))
                     (drop! eff-r)))))))))
    (hash-put! (fed-firewall-state-sort-registry-ht fw)
               sort-id
               (make-%fed-sort-entry sort-id sort-name admit-fn)))
  (void))

(def (fed-envelope-sort-registered? (fw : fed-firewall-state) (sort-id : :fixnum)) => :boolean
  (if (hash-key? (fed-firewall-state-sort-registry-ht fw) sort-id) #t #f))

(def (fed-registered-envelope-sorts (fw : fed-firewall-state)) => :list
  (map (lambda (kv)
         (let ((e (:- (cdr kv) %fed-sort-entry)))
           (cons (%fed-sort-entry-sort-id e) (%fed-sort-entry-sort-name e))))
       (hash->list (fed-firewall-state-sort-registry-ht fw))))

(def (fed-firewall-create
       (local-merkle : :integer)
       (local-layout : :fixnum)
       (local-vocab : :fixnum)
       (shared-key-lo : :fixnum)
       tau-cert-mnats: (tau-cert-mnats : :fixnum := +fed-tau-cert-mnats+)
       eps-hw-milli:   (eps-hw-milli : :fixnum := +fed-default-eps-hw-milli+)
       total-weight:   (total-weight : :fixnum := 100)
       catch-weight:   (catch-weight : :fixnum := 90)
       reward:         (reward : :fixnum := 50)) => fed-firewall-state
  (let ((sorts (make-hash-table-eqv size: 16)))
    (hash-put! sorts +fed-sort-universal+
               (make-%fed-sort-entry +fed-sort-universal+ 'universal %fed-admit-universal-sort))
    (hash-put! sorts +fed-sort-isomorphic+
               (make-%fed-sort-entry +fed-sort-isomorphic+ 'isomorphic %fed-admit-isomorphic-sort))
    (make-fed-firewall-state
      local-merkle local-layout local-vocab shared-key-lo
      tau-cert-mnats eps-hw-milli total-weight catch-weight reward
      (make-atomic-fxbox +fed-full-obligation-mask+)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-hash-table-eq size: 32)
      (make-hash-table-eq size: 32)
      sorts
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (fed-firewall-high-water-seq (fw : fed-firewall-state) (peer-id : :symbol)) => :integer
  (hash-ref (fed-firewall-state-high-water-ht fw) peer-id 0))

;; Zero-Trust Byzantine Ingress Firewall:
;; Enforces universal wire/MAC/bounds/replay/tropical-risk/Sybil gates first,
;; then dispatches to the registered sort policy (failing closed on unknown sorts).
(def (fed-firewall-admit-frame!
       (fw : fed-firewall-state)
       (peer-id : :symbol)
       (src : :u8vector)
       (src-off : :fixnum)
       (frame-len : :fixnum)
       (local-step-risk : :fixnum)
       (cross-silicon-pen : :fixnum)
       (stake-bond : :fixnum)
       (ascent-ok? : :boolean)
       (observed-diff-milli : :fixnum)
       (margin-milli : :fixnum)
       recertified-mask: (recertified-mask : :fixnum := +fed-full-obligation-mask+))
     => fed-ingress-verdict
  (let* ((drop!
           (lambda (eff-risk)
             (atomic-fxbox-fetch-add! (fed-firewall-state-dropped-count fw) 1 (memory-order relaxed))
             (make-fed-ingress-verdict 'reject-drop #f 0 0 eff-risk 0 #f)))
         (slash!
           (lambda (eff-risk)
             (atomic-fxbox-fetch-add! (fed-firewall-state-slashed-count fw) 1 (memory-order relaxed))
             (make-fed-ingress-verdict 'slash-byzantine #f 0 stake-bond eff-risk 0 #f)))
         (hdr (fed-decode-envelope-header src src-off frame-len (fed-firewall-state-shared-key-lo fw))))
    (if (not hdr)
      (drop! 0)
      (let* ((bid   (fed-envelope-hdr-bucket-id hdr))
             (cap   (staging-bucket-capacity-bytes bid))
             (plen  (fed-envelope-hdr-payload-bytes hdr))
             (seq   (fed-envelope-hdr-seq-generation hdr))
             (hw    (fed-firewall-high-water-seq fw peer-id))
             (eff-r (fed-compose-tropical-risk
                      (fed-envelope-hdr-risk-lcb-mnats hdr)
                      local-step-risk
                      cross-silicon-pen))
             (entry (hash-ref (fed-firewall-state-sort-registry-ht fw)
                              (fed-envelope-hdr-envelope-sort hdr) #f)))
        (if (or (not (fed-envelope-hdr-mac-valid? hdr))
                (fx<= cap +fed-env-hdr-bytes+)
                (fx> (fx+ plen +fed-env-hdr-bytes+) cap)
                (<= seq hw)
                (> eff-r (fed-firewall-state-tau-cert-mnats fw))
                (not (fed-sybil-deterred?
                       (fed-firewall-state-total-weight fw)
                       (fed-firewall-state-catch-weight fw)
                       (fed-firewall-state-reward fw)
                       stake-bond))
                (not entry))
          (drop! eff-r)
          ((%fed-sort-entry-admit-fn (:- entry %fed-sort-entry))
           fw peer-id hdr src src-off eff-r stake-bond ascent-ok?
           observed-diff-milli margin-milli recertified-mask drop! slash!))))))

;; Idempotent `UC -> IP` escape deflection ledger.
(def (fed-deflect-uc-to-ip-escape!
       (fw : fed-firewall-state)
       (peer-id : :symbol)
       (seq-gen : :integer)) => :boolean
  (let* ((ht   (fed-firewall-state-escape-dedup-ht fw))
         (prev (hash-ref ht peer-id 0)))
    (if (> seq-gen prev)
      (begin
        (hash-put! ht peer-id seq-gen)
        (atomic-fxbox-fetch-add! (fed-firewall-state-uc-deflected-count fw) 1 (memory-order relaxed))
        #t)
      #f)))

;; `Bucket-3` `2 x 8 MiB` Ping-Pong `SIGKILL` hot-takeover planner (`< 16` tail tokens).
(def (fed-plan-sigkill-takeover
       (recovered-active-slot : :fixnum)
       (recovered-gen : :integer)
       (local-prev-gen : :integer)
       (tail-tokens : :fixnum))
  (if (or (fx< tail-tokens 0) (fx> tail-tokens +fed-max-tail-recompute-toks+))
    (values #f 0 0)
    (let ((nslot (ping-pong-takeover-next-slot recovered-active-slot))
          (ngen  (ping-pong-takeover-next-generation recovered-gen local-prev-gen)))
      (values #t nslot ngen))))

(def (fed-firewall-commit-pingpong-slot!
       (fw : fed-firewall-state)
       (next-slot : :fixnum)
       (next-gen : :fixnum)) => :void
  (atomic-fxbox-set! (fed-firewall-state-pingpong-slot-af fw) (fxand next-slot 1) (memory-order release))
  (atomic-fxbox-set! (fed-firewall-state-pingpong-gen-af fw) next-gen (memory-order release))
  (void))

(def (fed-firewall-stats (fw : fed-firewall-state)) => :list
  `((admitted-zero-gpu  . ,(atomic-fxbox-ref (fed-firewall-state-admitted-zero-gpu fw) (memory-order acquire)))
    (tie-reanchor-count . ,(atomic-fxbox-ref (fed-firewall-state-tie-reanchor-count fw) (memory-order acquire)))
    (dropped-count      . ,(atomic-fxbox-ref (fed-firewall-state-dropped-count fw) (memory-order acquire)))
    (slashed-count      . ,(atomic-fxbox-ref (fed-firewall-state-slashed-count fw) (memory-order acquire)))
    (uc-deflected-count . ,(atomic-fxbox-ref (fed-firewall-state-uc-deflected-count fw) (memory-order acquire)))
    (pingpong-slot      . ,(atomic-fxbox-ref (fed-firewall-state-pingpong-slot-af fw) (memory-order acquire)))
    (pingpong-gen       . ,(atomic-fxbox-ref (fed-firewall-state-pingpong-gen-af fw) (memory-order acquire)))
    (cert-mask          . ,(atomic-fxbox-ref (fed-firewall-state-cert-mask-af fw) (memory-order acquire)))))

(.def (EpistemicFederationEngine. self [AlgorithmEngineBase.])
  feature-name:        'epistemic-federation-engine
  implementation-name: 'edvm-extensible-byzantine-staging-ring-engine
  envelope-hdr-bytes:  +fed-env-hdr-bytes+
  max-uc-qps:          +fed-max-uc-qps+
  tau-cert-mnats:      +fed-tau-cert-mnats+
  max-tail-tokens:     +fed-max-tail-recompute-toks+)
