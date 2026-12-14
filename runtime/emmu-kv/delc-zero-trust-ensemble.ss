;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Pillar 6: Zero-Trust Distributed Ensemble Codec & Weaver KDF
;;; Capability Escrow (`runtime/emmu-kv/delc-zero-trust-ensemble.ss`, REQ-DELC-10).
;;;
;;; Pure Gerbil Scheme (ZERO C/FFI, ZERO `Any`, POO + tracked CLOS-MOP):
;;;   1. Weaver RFC-5869 HKDF-SHA256 Tenant-Scoped Key Derivation:
;;;      derives 32-byte per-(domain_tag, lease_epoch, model_digest) capability keys
;;;      gated on `hkdf-sha256-kat-ok?` and provides domain-isolated single-flight
;;;      HMAC-SHA256 keys (closing cross-tenant `sf-compute-key!` collisions).
;;;   2. Sliding Burn-Lease Capability Ledger (`delc-burn-lease`):
;;;      enforces monotonic `burn_spent + step_cost <= burn_limit`, `now_epoch <= expiry`,
;;;      and immediate revocation with zero negative/overflow wraparound.
;;;   3. L1 Wire-Exact 284-Byte mTLS Speculative Tree Graft Codec (`+delc-graft-wire-bytes+ = 284`):
;;;      packs/unpacks `[magic:4 | flags:4 | domain:8 | epoch:8 | burn_rem:8 | h_spine:32 |
;;;      root_pos:8 | tree_len:4 | tok_ids:128 | parents:16 | h_dirty:32 | hmac_sha256:32]`.
;;;      Enforces exact 284B framing, `tree_len` in `[1, 32]`, strict DAG acyclicity
;;;      (`parent[i] < i` for `i > 0`, `parent[0] == 0`), constant-time HMAC-SHA256
;;;      verification, tenant domain isolation, and active lease admissibility.
;;;   4. L2 H20a Sink-Tail Compression Planner (`delc-plan-sink-tail-paging`):
;;;      guarantees mandatory Attention Sink `[0 .. sink-1]` + Recency Tail
;;;      `[total-tail .. total-1]` preservation with exact compression ratio >= 1.0
;;;      (achieving >= 3.95x compression on long-context KV page tables).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        :std/vector/u8vector
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256))

(export
  +delc-graft-wire-bytes+
  +delc-graft-max-tree-len+
  +delc-graft-flag-aead+
  +delc-graft-flag-audit-0ulp+
  +delc-graft-flag-sink-tail+
  +delc-sink-tail-scale+
  +delc-sink-tail-ratio-floor+
  (struct-out delc-burn-lease)
  (struct-out delc-sink-tail-plan)
  delc-lease-create
  delc-lease-admissible?
  delc-lease-consume!
  delc-lease-revoke!
  delc-kdf-derive-tenant-key
  delc-domain-single-flight-key
  delc-graft-pack-284b
  delc-graft-unpack-284b
  delc-plan-sink-tail-fast
  delc-plan-sink-tail-paging
  delc-bind-fabric-governor!
  delc-fabric-governor-ref
  delc-kv-transfer-closed?
  delc-kv-transfer-close!
  delc-kv-transfer-reopen!
  delc-kv-post-close-blocks
  delc-record-slice-overlap-block!
  delc-slice-overlap-blocks
  delc-record-offload-ms!
  delc-offload-ms-total
  delc-record-restore-ms!
  delc-restore-ms-total
  delc-record-sink-tail-transfer!
  delc-sink-tail-transfer-conserved?
  delc-sink-tail-transfer-stats
  delc-reset-sink-tail-transfer-stats!
  delc-compute-pillar6-turn-metrics
  DelcZeroTrustEnsembleEngine.)

(def +delc-graft-wire-bytes+    284)
(def +delc-graft-mac-offset+    252)
(def +delc-graft-max-tree-len+  32)
(def +delc-graft-flag-aead+       1)
(def +delc-graft-flag-audit-0ulp+ 2)
(def +delc-graft-flag-sink-tail+  4)
(def +delc-sink-tail-scale+       100)
(def +delc-sink-tail-ratio-floor+ 395)

(def +delc-u64-max+ #xFFFFFFFFFFFFFFFF)
(def +delc-u32-max+ #xFFFFFFFF)

(def +delc-weaver-info-prefix+ (string->utf8 "delc-weaver-p6-v1"))
(def +delc-sf-dom-prefix+      (string->utf8 "delc-sf-tenant-v1"))
(def +delc-graft-magic+        (u8vector 68 76 71 54)) ;; "DLG6"

(def (%u64-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +delc-u64-max+)))

(def (%u32-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +delc-u32-max+)))

;; Constant-time 32-byte MAC comparison (zero early-exit timing oracle).
(def (%ct-u8-eq32? (a : :u8vector) (a-off : :fixnum)
                   (b : :u8vector) (b-off : :fixnum)) => :boolean
  (if (or (fx< (u8vector-length a) (fx+ a-off 32))
          (fx< (u8vector-length b) (fx+ b-off 32)))
    #f
    (let lp ((i 0) (diff 0))
      (if (fx>= i 32)
        (fx= diff 0)
        (lp (fx+ i 1)
            (fxior diff
                   (fxxor (u8vector-ref a (fx+ a-off i))
                          (u8vector-ref b (fx+ b-off i)))))))))

;; ── 1. Sliding Burn-Lease Capability Ledger (Atomic Mutex + Replay Filter) ──

(def +delc-replay-cache-max+ 4096)

(defstruct delc-burn-lease
  (mu
   seen-macs
   (domain-tag   : :fixnum)
   (lease-epoch  : :fixnum)
   (expiry-epoch : :fixnum)
   (burn-limit   : :fixnum)
   (burn-spent   : :fixnum)
   (revoked?     : :boolean))
  final: #t)

(def (%with-lease-lock (lease : delc-burn-lease) thunk)
  (with-completion-fifo-gate (delc-burn-lease-mu lease) (thunk)))

(def (delc-lease-create (domain-tag : :fixnum)
                        (lease-epoch : :fixnum)
                        (expiry-epoch : :fixnum)
                        (burn-limit : :fixnum))
  (if (or (fx<= domain-tag 0)
          (fx< lease-epoch 0)
          (fx< expiry-epoch lease-epoch)
          (fx< burn-limit 0))
    #f
    (make-delc-burn-lease (make-completion-fifo-gate 'delc-burn-lease) (make-hash-table)
                          domain-tag lease-epoch expiry-epoch burn-limit 0 #f)))

(def (%lease-admissible-locked? lease (req-domain : :fixnum)
                                (now-epoch : :fixnum)
                                (step-cost : :fixnum)) => :symbol
  (cond
    ((delc-burn-lease-revoked? lease) 'lease-revoked)
    ((not (fx= (delc-burn-lease-domain-tag lease) req-domain)) 'domain-mismatch)
    ((fx< now-epoch (delc-burn-lease-lease-epoch lease)) 'lease-not-yet-active)
    ((fx> now-epoch (delc-burn-lease-expiry-epoch lease)) 'lease-expired)
    ((fx< step-cost 0) 'invalid-burn-cost)
    ((> (+ (delc-burn-lease-burn-spent lease) step-cost)
        (delc-burn-lease-burn-limit lease))
     'burn-exhausted)
    (else 'ok)))

(def (delc-lease-admissible? lease (req-domain : :fixnum)
                             (now-epoch : :fixnum)
                             (step-cost : :fixnum := 0)) => :symbol
  (if (not (delc-burn-lease? lease))
    'invalid-lease
    (%with-lease-lock lease
      (lambda () (%lease-admissible-locked? lease req-domain now-epoch step-cost)))))

(def (delc-lease-consume! lease (req-domain : :fixnum)
                          (now-epoch : :fixnum)
                          (step-cost : :fixnum)) => :symbol
  (if (not (delc-burn-lease? lease))
    'invalid-lease
    (%with-lease-lock lease
      (lambda ()
        (let ((st (%lease-admissible-locked? lease req-domain now-epoch step-cost)))
          (when (eq? st 'ok)
            (delc-burn-lease-burn-spent-set!
              lease (fx+ (delc-burn-lease-burn-spent lease) step-cost)))
          st)))))

(def (%lease-consume-unique-mac! lease mac32 (req-domain : :fixnum)
                                 (frame-epoch : :integer) (frame-burn : :integer)
                                 (now-epoch : :fixnum) (step-cost : :fixnum)) => :symbol
  (if (not (delc-burn-lease? lease))
    'invalid-lease
    (%with-lease-lock lease
      (lambda ()
        (let ((st (%lease-admissible-locked? lease req-domain now-epoch step-cost))
              (sm (delc-burn-lease-seen-macs lease)))
          (cond
            ((not (eq? st 'ok)) st)
            ((not (= frame-epoch (delc-burn-lease-lease-epoch lease))) 'lease-epoch-mismatch)
            ((> frame-epoch now-epoch) 'future-frame-epoch)
            ((> frame-burn (delc-burn-lease-burn-limit lease)) 'invalid-burn-claim)
            ((hash-get sm mac32) 'replay-detected)
            ((fx>= (hash-length sm) +delc-replay-cache-max+) 'replay-cache-saturated)
            (else
             (hash-put! sm mac32 #t)
             (delc-burn-lease-burn-spent-set!
               lease (fx+ (delc-burn-lease-burn-spent lease) step-cost))
             'ok)))))))

(def (delc-lease-revoke! lease) => :void
  (when (delc-burn-lease? lease)
    (%with-lease-lock lease
      (lambda () (delc-burn-lease-revoked?-set! lease #t))))
  (void))

;; ── 2. Weaver RFC-5869 HKDF-SHA256 Tenant Key & Domain Single-Flight Key ────

;; Derive 32-byte tenant capability key via RFC-5869 HKDF-SHA256:
;;   salt = domain_tag (u64 BE) || lease_epoch (u64 BE)
;;   PRK  = HMAC-SHA256(salt, master_secret)
;;   OKM  = HMAC-SHA256(PRK, "delc-weaver-p6-v1" || model_digest (u64 BE) || 0x01)
(def (delc-kdf-derive-tenant-key master-secret (domain-tag : :fixnum)
                                 (lease-epoch : :fixnum) model-digest)
  (if (or (not (hkdf-sha256-kat-ok?))
          (not (u8vector? master-secret))
          (fx< (u8vector-length master-secret) 16)
          (fx<= domain-tag 0)
          (fx< lease-epoch 0)
          (not (%u64-exact? model-digest)))
    #f
    (let ((salt (make-u8vector 16 0))
          (info (make-u8vector 26 0)))
      (u8vector-u64-set! salt 0 domain-tag big)
      (u8vector-u64-set! salt 8 lease-epoch big)
      (subu8vector-move! +delc-weaver-info-prefix+ 0 17 info 0)
      (u8vector-u64-set! info 17 model-digest big)
      (u8vector-set! info 25 1)
      (let ((prk (host-crypto-hmac-sha256 salt master-secret)))
        (host-crypto-hmac-sha256 prk info)))))

;; Domain-isolated single-flight key: binds tenant KDF key + domain_tag + base sf-key
;; via HMAC-SHA256, making cross-tenant single-flight key collisions impossible.
(def (delc-domain-single-flight-key tenant-key (domain-tag : :fixnum)
                                    zone-root32 edb-digest model-digest
                                    (quant-mode : :fixnum) (decode-flags : :fixnum)
                                    seed fact-kt)
  (let ((base32 (make-u8vector 32 0)))
    (if (or (not (u8vector? tenant-key))
            (fx< (u8vector-length tenant-key) 32)
            (fx<= domain-tag 0)
            (not (fx= (sf-compute-key! zone-root32 edb-digest model-digest
                                       quant-mode decode-flags seed fact-kt base32)
                      1)))
      #f
      (let ((msg (make-u8vector 57 0)))
        (subu8vector-move! +delc-sf-dom-prefix+ 0 17 msg 0)
        (u8vector-u64-set! msg 17 domain-tag big)
        (subu8vector-move! base32 0 32 msg 25)
        (host-crypto-hmac-sha256 tenant-key msg)))))

;; ── 3. L1 Wire-Exact 284-Byte mTLS Speculative Tree Graft Codec ─────────────

;; Validate acyclic tree parent array:
;;   - length == 16 bytes (packing 32 x 4-bit parent indices in [0, 15], or 0 for i=0)
;;   - For every node i in [1, tree_len - 1]: parent(i) < i (strict DAG topological order)
;;   - For i = 0: parent(0) == 0.
(def (%pack-parents-16b (parents : :u32vector) (tree-len : :fixnum) (dst : :u8vector) (off : :fixnum))
  => :boolean
  (if (or (fx< tree-len 1) (fx> tree-len +delc-graft-max-tree-len+)
          (fx< (u32vector-length parents) tree-len))
    #f
    (let lp ((i 0))
      (if (fx>= i tree-len)
        #t
        (let ((p (u32vector-ref parents i)))
          (if (or (and (fx= i 0) (not (fx= p 0)))
                  (and (fx> i 0) (or (fx< p 0) (fx>= p i) (fx> p 15))))
            #f
            (let* ((bi (fx+ off (fxarithmetic-shift-right i 1)))
                   (cur (u8vector-ref dst bi)))
              (u8vector-set! dst bi
                (if (fx= (fxand i 1) 0)
                  (fxior (fxand cur #xF0) (fxand p #x0F))
                  (fxior (fxand cur #x0F) (fxarithmetic-shift-left (fxand p #x0F) 4))))
              (lp (fx+ i 1)))))))))

(def (%unpack-and-verify-parents-16b (src : :u8vector) (off : :fixnum) (tree-len : :fixnum))
  (if (or (fx< tree-len 1) (fx> tree-len +delc-graft-max-tree-len+))
    #f
    (let ((out (make-u32vector tree-len 0)))
      (let lp ((i 0))
        (if (fx>= i tree-len)
          out
          (let* ((b (u8vector-ref src (fx+ off (fxarithmetic-shift-right i 1))))
                 (p (if (fx= (fxand i 1) 0)
                      (fxand b #x0F)
                      (fxand (fxarithmetic-shift-right b 4) #x0F))))
            (if (or (and (fx= i 0) (not (fx= p 0)))
                    (and (fx> i 0) (fx>= p i)))
              #f
              (begin
                (u32vector-set! out i p)
                (lp (fx+ i 1))))))))))

;; Pack an exact 284-byte authenticated speculative tree graft frame.
;; Returns a 284-byte `u8vector` on success, or `#f` fail-closed on any violation.
(def (delc-graft-pack-284b tenant-key (domain-tag : :fixnum) (lease-epoch : :fixnum)
                           (burn-rem : :fixnum) (flags : :fixnum)
                           h-spine32 (draft-root-pos : :fixnum)
                           tok-ids-u32 parents-u32 h-dirty32)
  (if (or (not (u8vector? tenant-key)) (fx< (u8vector-length tenant-key) 32)
          (fx<= domain-tag 0) (fx< lease-epoch 0) (fx< burn-rem 0)
          (not (%u32-exact? flags))
          (not (u8vector? h-spine32)) (fx< (u8vector-length h-spine32) 32)
          (not (%u64-exact? draft-root-pos))
          (not (u32vector? tok-ids-u32))
          (not (u32vector? parents-u32))
          (not (u8vector? h-dirty32)) (fx< (u8vector-length h-dirty32) 32))
    #f
    (let ((tlen (u32vector-length tok-ids-u32)))
      (if (or (fx< tlen 1) (fx> tlen +delc-graft-max-tree-len+)
              (fx< (u32vector-length parents-u32) tlen))
        #f
        (let ((buf (make-u8vector +delc-graft-wire-bytes+ 0)))
          ;; [0..3] Magic "DLG6"
          (subu8vector-move! +delc-graft-magic+ 0 4 buf 0)
          ;; [4..7] flags (always set AEAD/MAC bit)
          (u8vector-u32-set! buf 4 (fxior flags +delc-graft-flag-aead+) big)
          ;; [8..31] domain_tag, lease_epoch, burn_remaining
          (u8vector-u64-set! buf 8  domain-tag big)
          (u8vector-u64-set! buf 16 lease-epoch big)
          (u8vector-u64-set! buf 24 burn-rem big)
          ;; [32..63] h_spine
          (subu8vector-move! h-spine32 0 32 buf 32)
          ;; [64..71] draft_root_pos
          (u8vector-u64-set! buf 64 draft-root-pos big)
          ;; [72..75] tree_len
          (u8vector-u32-set! buf 72 tlen big)
          ;; [76..203] up to 32 x u32 token IDs
          (let lp ((i 0))
            (when (fx< i tlen)
              (u8vector-u32-set! buf (fx+ 76 (fx* i 4)) (u32vector-ref tok-ids-u32 i) big)
              (lp (fx+ i 1))))
          ;; [204..219] packed acyclic parents (16 bytes)
          (if (not (%pack-parents-16b parents-u32 tlen buf 204))
            #f
            (begin
              ;; [220..251] h_dirty / witness digest
              (subu8vector-move! h-dirty32 0 32 buf 220)
              ;; [252..283] Weaver HMAC-SHA256 over header+body [0..251]
              (let* ((body (subu8vector buf 0 +delc-graft-mac-offset+))
                     (mac  (host-crypto-hmac-sha256 tenant-key body)))
                (subu8vector-move! mac 0 32 buf +delc-graft-mac-offset+)
                buf))))))))

;; Verify and unpack a 284-byte mTLS speculative tree graft frame fail-closed.
;; Returns a POO result object `(ok? reason ...)` with zero payload leaked on failure.
(def (delc-graft-unpack-284b frame tenant-key lease (req-domain : :fixnum)
                             (now-epoch : :fixnum) (step-cost : :fixnum := 1))
  (let ((reject (lambda (why)
                  (.o (ok? := #f) (reason := why) (wire-bytes := (if (u8vector? frame) (u8vector-length frame) 0))
                      (tree-len := 0) (tokens := #f) (parents := #f) (h-spine := #f)))))
    (cond
      ((or (not (u8vector? frame)) (not (fx= (u8vector-length frame) +delc-graft-wire-bytes+)))
       (reject 'invalid-frame-length))
      ((not (and (fx= (u8vector-ref frame 0) 68)
                 (fx= (u8vector-ref frame 1) 76)
                 (fx= (u8vector-ref frame 2) 71)
                 (fx= (u8vector-ref frame 3) 54)))
       (reject 'invalid-magic))
      ((or (not (u8vector? tenant-key)) (fx< (u8vector-length tenant-key) 32))
       (reject 'invalid-tenant-key))
      (else
       (let* ((body     (subu8vector frame 0 +delc-graft-mac-offset+))
              (expected (host-crypto-hmac-sha256 tenant-key body)))
         (if (not (%ct-u8-eq32? expected 0 frame +delc-graft-mac-offset+))
           (reject 'mac-mismatch)
           (let* ((flags    (u8vector-u32-ref frame 4 big))
                  (f-dom    (u8vector-u64-ref frame 8 big))
                  (f-ep     (u8vector-u64-ref frame 16 big))
                  (f-burn   (u8vector-u64-ref frame 24 big))
                  (root-pos (u8vector-u64-ref frame 64 big))
                  (tlen     (u8vector-u32-ref frame 72 big)))
             (cond
               ((not (= f-dom req-domain))
                (reject 'domain-mismatch))
               ((fx= (fxand flags +delc-graft-flag-aead+) 0)
                (reject 'aead-flag-missing))
               ((or (fx< tlen 1) (fx> tlen +delc-graft-max-tree-len+))
                (reject 'invalid-tree-len))
               (else
                (let ((parents (%unpack-and-verify-parents-16b frame 204 tlen)))
                  (if (not parents)
                    (reject 'cyclic-tree-topology)
                    ;; Atomic lease-epoch + burn-claim + replay-MAC fence + burn debit!
                    (let ((lease-st (%lease-consume-unique-mac!
                                      lease expected req-domain f-ep f-burn now-epoch step-cost)))
                      (if (not (eq? lease-st 'ok))
                        (reject lease-st)
                        (let ((toks (make-u32vector tlen 0)))
                          (let lp ((i 0))
                            (when (fx< i tlen)
                              (u32vector-set! toks i (u8vector-u32-ref frame (fx+ 76 (fx* i 4)) big))
                              (lp (fx+ i 1))))
                          (.o (ok?            := #t)
                              (reason         := 'ok)
                              (wire-bytes     := +delc-graft-wire-bytes+)
                              (flags          := flags)
                              (domain-tag     := f-dom)
                              (lease-epoch    := f-ep)
                              (burn-remaining := f-burn)
                              (draft-root-pos := root-pos)
                              (tree-len       := tlen)
                              (tokens         := toks)
                              (parents        := parents)
                              (h-spine        := (subu8vector frame 32 64))
                              (h-dirty        := (subu8vector frame 220 252)))))))))))))))))

;; ── 4. L2 H20a Sink-Tail Compression Planner ────────────────────────────────

;; Fast typed Sink-Tail plan struct (zero POO allocation on hot offload/restore paths).
(defstruct delc-sink-tail-plan
  ((total-pages              : :fixnum)
   (sink-pages               : :fixnum)
   (tail-pages               : :fixnum)
   (bridge-pages             : :fixnum)
   (retained-pages           : :fixnum)
   (evicted-pages            : :fixnum)
   (effective-transfer-pages : :fixnum)
   (effective-elided-pages   : :fixnum)
   (avoided-bytes            : :integer)
   (compression-x100         : :fixnum)
   (target-met?              : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-sink-tail-plan)

;; Exact integer Sink-Tail certification `total * 100 >= retained * 395` with lossless
;; full-transfer fallback on short spans (zero POO allocation).
(def (delc-plan-sink-tail-fast (total-pages : :fixnum)
                               (sink-pages : :fixnum := 4)
                               (tail-pages : :fixnum := 24)
                               (bridge-pages : :fixnum := 4)
                               (page-bytes : :fixnum := 4096)) => delc-sink-tail-plan
  (let* ((tot    (fxmax 1 total-pages))
         (sk     (fxmin tot (fxmax 1 sink-pages)))
         (tl     (fxmin (fx- tot sk) (fxmax 1 tail-pages)))
         (br     (fxmin (fx- tot (fx+ sk tl)) (fxmax 0 bridge-pages)))
         (ret    (fx+ sk tl br))
         (ev     (fx- tot ret))
         (rx100  (fxquotient (* tot +delc-sink-tail-scale+) (fxmax 1 ret)))
         (met?   (>= (* tot +delc-sink-tail-scale+) (* ret +delc-sink-tail-ratio-floor+)))
         (eff-tx (if met? ret tot))
         (eff-el (if met? ev 0))
         (pbytes (fxmax 1 page-bytes))
         (saved  (if met? (* ev pbytes) 0)))
    (make-delc-sink-tail-plan tot sk tl br ret ev eff-tx eff-el saved rx100 met?)))

;; POO object projection of the exact single-source Sink-Tail plan.
(def (delc-plan-sink-tail-paging (total-pages : :fixnum)
                                 (sink-pages : :fixnum := 4)
                                 (tail-pages : :fixnum := 24)
                                 (bridge-pages : :fixnum := 4)
                                 (page-bytes : :fixnum := 4096))
  (using (p (delc-plan-sink-tail-fast total-pages sink-pages tail-pages bridge-pages page-bytes)
            :- delc-sink-tail-plan)
    (let ((ratio (fl/ (exact->inexact p.total-pages) (exact->inexact p.retained-pages))))
      (.o (total-pages              := p.total-pages)
          (sink-pages               := p.sink-pages)
          (tail-pages               := p.tail-pages)
          (bridge-pages             := p.bridge-pages)
          (retained-pages           := p.retained-pages)
          (evicted-pages            := p.evicted-pages)
          (effective-transfer-pages := p.effective-transfer-pages)
          (effective-elided-pages   := p.effective-elided-pages)
          (avoided-bytes            := p.avoided-bytes)
          (compression-x100         := p.compression-x100)
          (sink-preserved?          := (fx>= p.sink-pages (fxmin p.total-pages 1)))
          (tail-preserved?          := (or (fx<= p.total-pages p.sink-pages) (fx>= p.tail-pages 1)))
          (compression-ratio        := ratio)
          (h20a-target-met?         := p.target-met?)))))

(def %delc-efg-store-box            (make-atomic-box #f))
(def %delc-kv-closed-b              (make-atomic-fxbox 0))
(def %delc-kv-post-close-blocks     (make-atomic-fxbox 0))
(def %delc-kv-slice-overlap-blocks  (make-atomic-fxbox 0))
(def %delc-kv-offload-us-total      (make-atomic-fxbox 0))
(def %delc-kv-restore-us-total      (make-atomic-fxbox 0))
(def %delc-st-plans                 (make-atomic-fxbox 0))
(def %delc-st-certified             (make-atomic-fxbox 0))
(def %delc-st-total-pages           (make-atomic-fxbox 0))
(def %delc-st-effective-pages       (make-atomic-fxbox 0))
(def %delc-st-elided-pages          (make-atomic-fxbox 0))
(def %delc-st-bytes-avoided         (make-atomic-fxbox 0))
(def %delc-st-max-ratio-x100        (make-atomic-fxbox 0))

(def (%delc-atomic-max! fxbox (cand : :fixnum)) => :fixnum
  (let loop ()
    (let ((cur (atomic-fxbox-ref fxbox (memory-order acquire))))
      (if (fx<= cand cur)
        cur
        (let ((prev (atomic-fxbox-compare-and-swap! fxbox cur cand (memory-order acquire-release))))
          (if (fx= prev cur) cand (loop)))))))

(def (delc-bind-fabric-governor! efg-opt) => :void
  (atomic-box-set! %delc-efg-store-box
                   (if (efg-store? efg-opt) efg-opt #f)
                   (memory-order release))
  (void))

(def (delc-fabric-governor-ref)
  (atomic-box-ref %delc-efg-store-box (memory-order acquire)))

(def (delc-kv-transfer-closed?) => :boolean
  (fx= (atomic-fxbox-ref %delc-kv-closed-b (memory-order acquire)) 1))

;; Exact-once atomic KV transfer close fence cascading into bound fabric governor.
(def (delc-kv-transfer-close!) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap! %delc-kv-closed-b 1 (memory-order acquire-release)) 0))
        (efg    (delc-fabric-governor-ref)))
    (when (efg-store? efg)
      (efg-close! efg))
    first?))

(def (delc-kv-transfer-reopen!) => :void
  (atomic-fxbox-set! %delc-kv-closed-b 0 (memory-order release))
  (void))

(def (delc-kv-post-close-blocks) => :fixnum
  (atomic-fxbox-ref %delc-kv-post-close-blocks (memory-order acquire)))

(def (delc-record-slice-overlap-block!) => :void
  (atomic-fxbox-fetch-add! %delc-kv-slice-overlap-blocks 1 (memory-order relaxed))
  (void))

(def (delc-slice-overlap-blocks) => :fixnum
  (atomic-fxbox-ref %delc-kv-slice-overlap-blocks (memory-order acquire)))

(def (%delc-ms->us (dt-ms : :flonum)) => :fixnum
  (if (and (flfinite? dt-ms) (fl> dt-ms 0.0))
    (let ((u (inexact->exact (floor (fl* dt-ms 1000.0)))))
      (if (and (fixnum? u) (fx> u 0)) u 0))
    0))

(def (delc-record-offload-ms! (dt-ms : :flonum)) => :fixnum
  (let ((us (%delc-ms->us dt-ms)))
    (if (fx> us 0)
      (fx+ (atomic-fxbox-fetch-add! %delc-kv-offload-us-total us (memory-order relaxed)) us)
      (atomic-fxbox-ref %delc-kv-offload-us-total (memory-order acquire)))))

(def (delc-offload-ms-total) => :flonum
  (fl/ (fixnum->flonum (atomic-fxbox-ref %delc-kv-offload-us-total (memory-order acquire))) 1000.0))

(def (delc-record-restore-ms! (dt-ms : :flonum)) => :fixnum
  (let ((us (%delc-ms->us dt-ms)))
    (if (fx> us 0)
      (fx+ (atomic-fxbox-fetch-add! %delc-kv-restore-us-total us (memory-order relaxed)) us)
      (atomic-fxbox-ref %delc-kv-restore-us-total (memory-order acquire)))))

(def (delc-restore-ms-total) => :flonum
  (fl/ (fixnum->flonum (atomic-fxbox-ref %delc-kv-restore-us-total (memory-order acquire))) 1000.0))

;; Authoritative single-source Sink-Tail transfer recorder coupled to bound fabric governor.
;; Runs strictly on the zero-POO fast struct path for sub-microsecond hot-path execution.
(def (delc-record-sink-tail-transfer! (total-pages : :fixnum)
                                      (page-bytes : :fixnum := 4096)
                                      (sink-pages : :fixnum := 4)
                                      (tail-pages : :fixnum := 24)
                                      (bridge-pages : :fixnum := 4)) => delc-sink-tail-plan
  (if (delc-kv-transfer-closed?)
    (begin
      (atomic-fxbox-fetch-add! %delc-kv-post-close-blocks 1 (memory-order relaxed))
      (delc-plan-sink-tail-fast 1 sink-pages tail-pages bridge-pages page-bytes))
    (let* ((plan (delc-plan-sink-tail-fast total-pages sink-pages tail-pages bridge-pages page-bytes))
           (efg  (delc-fabric-governor-ref)))
      (when (and (efg-store? efg) (not (efg-closed? efg)) (fx> total-pages 0) (fx> page-bytes 0))
        (efg-certify-sink-tail-paging! efg total-pages sink-pages tail-pages bridge-pages page-bytes))
      (using (p plan :- delc-sink-tail-plan)
        (when (fx> total-pages 0)
          (atomic-fxbox-fetch-add! %delc-st-plans 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %delc-st-total-pages p.total-pages (memory-order relaxed))
          (atomic-fxbox-fetch-add! %delc-st-effective-pages p.effective-transfer-pages (memory-order relaxed))
          (when p.target-met?
            (atomic-fxbox-fetch-add! %delc-st-certified 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %delc-st-elided-pages p.effective-elided-pages (memory-order relaxed))
            (when (and (fixnum? p.avoided-bytes) (fx> p.avoided-bytes 0))
              (atomic-fxbox-fetch-add! %delc-st-bytes-avoided p.avoided-bytes (memory-order relaxed)))
            (%delc-atomic-max! %delc-st-max-ratio-x100 p.compression-x100))))
      plan)))

(def (delc-sink-tail-transfer-conserved?) => :boolean
  (let ((tot  (atomic-fxbox-ref %delc-st-total-pages (memory-order acquire)))
        (eff  (atomic-fxbox-ref %delc-st-effective-pages (memory-order acquire)))
        (elid (atomic-fxbox-ref %delc-st-elided-pages (memory-order acquire))))
    (and (fx= (fx+ eff elid) tot)
         (fx<= eff tot)
         (fx>= elid 0))))

(def (delc-sink-tail-transfer-stats)
  (hash ("closed" (delc-kv-transfer-closed?))
        ("plans" (atomic-fxbox-ref %delc-st-plans (memory-order acquire)))
        ("certified" (atomic-fxbox-ref %delc-st-certified (memory-order acquire)))
        ("total_pages" (atomic-fxbox-ref %delc-st-total-pages (memory-order acquire)))
        ("effective_transfer_pages" (atomic-fxbox-ref %delc-st-effective-pages (memory-order acquire)))
        ("elided_pages" (atomic-fxbox-ref %delc-st-elided-pages (memory-order acquire)))
        ("avoided_bytes" (atomic-fxbox-ref %delc-st-bytes-avoided (memory-order acquire)))
        ("max_ratio_x100" (atomic-fxbox-ref %delc-st-max-ratio-x100 (memory-order acquire)))
        ("slice_overlap_blocks" (delc-slice-overlap-blocks))
        ("post_close_blocks" (delc-kv-post-close-blocks))
        ("offload_ms_total" (delc-offload-ms-total))
        ("restore_ms_total" (delc-restore-ms-total))
        ("conserved" (delc-sink-tail-transfer-conserved?))))

(def (delc-reset-sink-tail-transfer-stats!) => :void
  (atomic-fxbox-set! %delc-kv-closed-b 0 (memory-order release))
  (atomic-fxbox-set! %delc-kv-post-close-blocks 0 (memory-order release))
  (atomic-fxbox-set! %delc-kv-slice-overlap-blocks 0 (memory-order release))
  (atomic-fxbox-set! %delc-kv-offload-us-total 0 (memory-order release))
  (atomic-fxbox-set! %delc-kv-restore-us-total 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-plans 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-certified 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-total-pages 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-effective-pages 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-elided-pages 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-bytes-avoided 0 (memory-order release))
  (atomic-fxbox-set! %delc-st-max-ratio-x100 0 (memory-order release))
  (void))

;; Compute Pillar 6 live session turn telemetry (pure, zero side effects).
(def (delc-compute-pillar6-turn-metrics (domain-tag : :fixnum)
                                        (lease-epoch : :fixnum)
                                        (total-pages : :fixnum)
                                        (graft-ok? : :boolean)
                                        (lease-ok? : :boolean))
  (let ((plan (delc-plan-sink-tail-paging (fxmax 1 total-pages) 4 24 4)))
    (list (cons 'pillar6_wire_bytes +delc-graft-wire-bytes+)
          (cons 'pillar6_domain_tag domain-tag)
          (cons 'pillar6_lease_epoch lease-epoch)
          (cons 'pillar6_kdf_kat_ok (hkdf-sha256-kat-ok?))
          (cons 'pillar6_graft_verified graft-ok?)
          (cons 'pillar6_lease_admitted lease-ok?)
          (cons 'pillar6_sink_tail_ratio (.@ plan compression-ratio))
          (cons 'pillar6_retained_pages (.@ plan retained-pages)))))

;; ── 5. Tracked CLOS-MOP Prototype (`DelcZeroTrustEnsembleEngine.`) ──────────

(.def (DelcZeroTrustEnsembleEngine. self [AlgorithmEngineBase.])
  feature-name: 'delc-graph-kv-pillar6-zero-trust-ensemble
  implementation-name: 'pure-scheme-weaver-hkdf-284b-graft-and-sink-tail-paging
  zero-ffi?: #t
  zero-ulp-exact?: #t
  graft-wire-bytes: +delc-graft-wire-bytes+
  max-tree-len: +delc-graft-max-tree-len+)

(def (%p6-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype DelcZeroTrustEnsembleEngine.)) ctx)
  (qualifier contract-and)
  (let ((kdf-ok?   (%p6-ctx-get ctx 'kdf-kat-ok? (hkdf-sha256-kat-ok?)))
        (aead-req? (%p6-ctx-get ctx 'require-aead? #t))
        (dom       (%p6-ctx-get ctx 'domain-tag 1))
        (wire-b    (%p6-ctx-get ctx 'graft-wire-bytes +delc-graft-wire-bytes+)))
    (and (boolean? kdf-ok?) kdf-ok?
         (boolean? aead-req?) aead-req?
         (fixnum? dom) (fx> dom 0)
         (fixnum? wire-b) (fx= wire-b +delc-graft-wire-bytes+))))

(defmethod/tracked (engine-capabilities (eng (prototype DelcZeroTrustEnsembleEngine.)))
  (qualifier policy-append)
  '(weaver-rfc5869-hkdf-sha256-tenant-kdf
    domain-isolated-single-flight-key
    sliding-burn-lease-escrow
    wire-exact-284b-mtls-speculative-tree-graft
    h20a-sink-tail-kv-compression))

(defmethod/tracked (engine-specialize (eng (prototype DelcZeroTrustEnsembleEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . l1-284b-mtls-graft-plus-l2-sink-tail-paging)
    (require-aead? . #t)
    (enforce-burn-lease? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype DelcZeroTrustEnsembleEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . weaver-kdf-domain-isolated-single-flight)
    (require-aead? . #t)
    (enforce-burn-lease? . #t)))
