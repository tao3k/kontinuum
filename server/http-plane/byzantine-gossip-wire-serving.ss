;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/byzantine-gossip-wire-serving
;;; Feature:   Cross-Node Wire Codec & Zero-Mutex HTTP Serving Adapter for
;;;            Zero-Authority Super-Byzantine Proof-Carrying Capsule Gossip
;;;            (`48.01` & `01.04`).
;;;
;;; Exposes 6 composable zero-mutex HTTP endpoints (routed via
;;; `server/http-plane/emmu-unified-serving-plane.ss`):
;;;   - `POST /v1/emmu/gossip/frame`    (begin 120Hz VSync verification frame)
;;;   - `POST /v1/emmu/gossip/admit`    (admit a wire-serialized remote capsule)
;;;   - `GET  /v1/emmu/gossip/state`    (export portable CRDT bitset + capsules)
;;;   - `POST /v1/emmu/gossip/sync`     (zero-authority wire CRDT peer sync)
;;;   - `POST /v1/emmu/gossip/revoke`   (coupled 44-bit epoch + causal-cone purge)
;;;   - `GET  /v1/emmu/gossip/metrics`  (128B `still`-slab gossip telemetry)
;;;
;;; Security Invariants:
;;;   - Hard wire size ceiling (`<= 2048 B` PCM header, `<= 2048 B` capsule),
;;;     Castagnoli `CRC32C` frame integrity, strict typed datum validation.
;;;   - Zero shared heap pointers across nodes: every synced remote capsule is
;;;     decoded from wire bytes and re-verified locally through the 9-gate
;;;     conformal firewall + Tier-C `2 * eps_hw` margin witness.
;;;   - Zero-Authority CRDT Safety: claimed remote bitset bits WITHOUT a valid
;;;     locally verified capsule are strictly ignored (immune to `> 51%` Sybil
;;;     bitset poisoning).
;;;   - Strictly ZERO raw OS mutexes, ZERO C/FFI imports, ZERO `Any`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector)
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ rc-opt-exact-int)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing :std/sync/atomic)

(export
  +byzantine-gossip-wire-version+
  +byzantine-gossip-wire-max-bytes+
  +byzantine-gossip-wire-max-lemmas+
  +byzantine-gossip-wire-max-features+
  +byzantine-gossip-wire-max-sync-envelopes+
  byzantine-gossip-envelope->wire-hash
  wire-hash->byzantine-gossip-envelope
  byzantine-gossip-envelope->wire-json
  wire-json->byzantine-gossip-envelope
  export-server-byzantine-gossip-state-hash
  sync-server-byzantine-gossip-wire-state!
  dispatch-byzantine-gossip-wire-route
  reset-byzantine-gossip-wire-serving! byzantine-gossip-wire-serving-fault-count reset-byzantine-gossip-wire-serving-fault-count!)
(def *byzantine-gossip-wire-serving-fault-count* (make-atomic-fxbox 0)) (def (byzantine-gossip-wire-serving-fault-count) => :fixnum (atomic-fxbox-ref *byzantine-gossip-wire-serving-fault-count* (memory-order acquire))) (def (reset-byzantine-gossip-wire-serving-fault-count!) => :void (atomic-fxbox-set! *byzantine-gossip-wire-serving-fault-count* 0 (memory-order release)) (void)) (def (%byzantine-gossip-wire-serving-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *byzantine-gossip-wire-serving-fault-count* 1 (memory-order relaxed)) #f)

(def +byzantine-gossip-wire-version+            1)
(def +byzantine-gossip-wire-max-bytes+          2048)
(def +byzantine-gossip-wire-max-lemmas+         64)
(def +byzantine-gossip-wire-max-features+       256)
(def +byzantine-gossip-wire-max-sync-envelopes+ 256)
(def +hex-digits+ "0123456789abcdef")

;; ============================================================================
;; 1. Bounded Hex & Castagnoli CRC32C Wire Helpers (Fail-Closed)
;; ============================================================================

(def (%u8vector->hex (u8v : :u8vector)) => :string
  (let* ((n   (u8vector-length u8v))
         (out (make-string (fx* n 2))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((b (u8vector-ref u8v i)))
        (string-set! out (fx* i 2)       (string-ref +hex-digits+ (fxarithmetic-shift-right b 4)))
        (string-set! out (fx+ (fx* i 2) 1) (string-ref +hex-digits+ (fxand b #x0F)))))
    out))

(def (%hex-nibble (ch : :char)) => :fixnum
  (let ((c (char->integer ch)))
    (cond
      ((and (fx>= c 48) (fx<= c 57))  (fx- c 48))
      ((and (fx>= c 97) (fx<= c 102)) (fx- c 87))
      ((and (fx>= c 65) (fx<= c 70))  (fx- c 55))
      (else -1))))

(def (%hex->u8vector (s : :string) (max-bytes : :fixnum))
  (let ((slen (string-length s)))
    (if (or (fx<= slen 0)
            (fx> slen (fx* max-bytes 2))
            (not (fx= (fxand slen 1) 0)))
      #f
      (let* ((n   (fxarithmetic-shift-right slen 1))
             (out (make-u8vector n 0)))
        (let lp ((i 0))
          (if (fx>= i n)
            out
            (let ((hi (%hex-nibble (string-ref s (fx* i 2))))
                  (lo (%hex-nibble (string-ref s (fx+ (fx* i 2) 1)))))
              (if (or (fx< hi 0) (fx< lo 0))
                #f
                (begin
                  (u8vector-set! out i (fxior (fxarithmetic-shift-left hi 4) lo))
                  (lp (fx+ i 1)))))))))))

(def (%compute-gossip-frame-crc32c (pcm-u8 : :u8vector) (cap-u8 : :u8vector)) => :fixnum
  (let* ((n1  (u8vector-length pcm-u8))
         (n2  (u8vector-length cap-u8))
         (buf (make-u8vector (fx+ n1 n2) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n1))
      (u8vector-set! buf i (u8vector-ref pcm-u8 i)))
    (do ((j 0 (fx+ j 1))) ((fx>= j n2))
      (u8vector-set! buf (fx+ n1 j) (u8vector-ref cap-u8 j)))
    (:- (crc32c-subu8vector buf 0 (fx+ n1 n2)) :fixnum)))

(def (%parse-u60-hex (s : :string))
  (let ((slen (string-length s)))
    (if (or (fx<= slen 0) (fx> slen 15))
      #f
      (let lp ((i 0) (acc 0))
        (if (fx>= i slen)
          acc
          (let ((nib (%hex-nibble (string-ref s i))))
            (if (fx< nib 0)
              #f
              (lp (fx+ i 1) (+ (* acc 16) nib)))))))))

(def (%valid-symbol-list? xs (max-len : :fixnum)) => :boolean
  (and (list? xs)
       (let lp ((cur xs) (n 0)) => :boolean
         (cond
           ((null? cur) #t)
           ((fx>= n max-len) #f)
           ((symbol? (car cur)) (lp (cdr cur) (fx+ n 1)))
           (else #f)))))

(def (%valid-solved-lemmas? xs) => :boolean
  (and (list? xs)
       (let lp ((cur xs) (n 0)) => :boolean
         (cond
           ((null? cur) #t)
           ((fx>= n +byzantine-gossip-wire-max-lemmas+) #f)
           (else
            (let ((e (car cur)))
              (and (list? e)
                   (fx= (length e) 5)
                   (symbol? (car e))
                   (%valid-symbol-list? (cadr e) 32)
                   (string? (caddr e))
                   (fx<= (string-length (:- (caddr e) :string)) 512)
                   (exact-integer? (list-ref e 3))
                   (fixnum? (list-ref e 4))
                   (fx>= (:- (list-ref e 4) :fixnum) 0)
                   (lp (cdr cur) (fx+ n 1)))))))))

(def (%parse-canonical-capsule-sexpr (cap-u8 : :u8vector))
  (with-catch
    %byzantine-gossip-wire-serving-record-fault-false!
    (lambda ()
      (let ((str (utf8->string cap-u8)))
        (call-with-input-string str
          (lambda (p)
            (let* ((d   (read p))
                   (nxt (read p)))
              (if (and (eof-object? nxt) (list? d) (fx= (length d) 14))
                d
                #f))))))))

(def (%encode-feature-token tok)
  (cond
    ((symbol? tok) (string-append "sym:" (symbol->string tok)))
    ((string? tok) (string-append "str:" tok))
    ((fixnum? tok) tok)
    (else #f)))

(def (%decode-feature-tokens raw)
  (if (not (list? raw))
    #f
    (let lp ((xs raw) (n 0) (acc '()))
      (cond
        ((null? xs) (reverse acc))
        ((fx>= n +byzantine-gossip-wire-max-features+) #f)
        (else
         (let ((v (car xs)))
           (cond
             ((fixnum? v)
              (lp (cdr xs) (fx+ n 1) (cons v acc)))
             ((string? v)
              (let ((len (string-length v)))
                (cond
                  ((and (fx>= len 4) (string=? (substring v 0 4) "sym:"))
                   (lp (cdr xs) (fx+ n 1) (cons (string->symbol (substring v 4 len)) acc)))
                  ((and (fx>= len 4) (string=? (substring v 0 4) "str:"))
                   (lp (cdr xs) (fx+ n 1) (cons (substring v 4 len) acc)))
                  (else
                   (lp (cdr xs) (fx+ n 1) (cons v acc))))))
             (else #f))))))))

;; ============================================================================
;; 2. Cross-Node Wire Codec (`byzantine-capsule-gossip-envelope <-> JSON`)
;; ============================================================================

(def (byzantine-gossip-envelope->wire-hash (env : byzantine-capsule-gossip-envelope))
  (using (ev env :- byzantine-capsule-gossip-envelope)
    (using (c ev.capsule :- thought-certified-lemma-capsule)
      (let ((crc (%compute-gossip-frame-crc32c ev.pcm-wire-bytes c.serialized-bytes)))
        (hash ("wire_version"        +byzantine-gossip-wire-version+)
              ("pcm_wire_hex"        (%u8vector->hex ev.pcm-wire-bytes))
              ("capsule_wire_hex"    (%u8vector->hex c.serialized-bytes))
              ("capsule_mac_hex"     (number->string c.capsule-mac-u60 16))
              ("ib_upper_bits"       c.ib-upper-bits)
              ("feature_tokens"      (filter (lambda (x) (not (not x)))
                                             (map %encode-feature-token ev.feature-tokens)))
              ("footprint_mask"      ev.footprint-mask)
              ("claimed_logit_milli" ev.claimed-logit-milli)
              ("frame_crc32c"        crc)
              ("pcm_bytes"           (u8vector-length ev.pcm-wire-bytes))
              ("capsule_bytes"       (u8vector-length c.serialized-bytes)))))))

(def (wire-hash->byzantine-gossip-envelope h)
  (if (not (hash-table? h))
    (values #f 'wire-envelope-not-object)
    (let ((wver    (hash-get h "wire_version"))
          (pcm-hx  (hash-get h "pcm_wire_hex"))
          (cap-hx  (hash-get h "capsule_wire_hex"))
          (mac-hx  (hash-get h "capsule_mac_hex"))
          (ib-bits (hash-get h "ib_upper_bits"))
          (ftoks-r (hash-get h "feature_tokens"))
          (fmask   (hash-get h "footprint_mask"))
          (clogit  (hash-get h "claimed_logit_milli"))
          (crc-in  (hash-get h "frame_crc32c")))
      (cond
        ((not (and (fixnum? wver) (fx= (:- wver :fixnum) +byzantine-gossip-wire-version+)))
         (values #f 'wire-version-unsupported))
        ((not (and (string? pcm-hx) (string? cap-hx) (string? mac-hx)))
         (values #f 'wire-hex-fields-missing))
        ((not (and (fixnum? ib-bits) (fx>= (:- ib-bits :fixnum) 0)
                   (fixnum? fmask)   (fx>= (:- fmask :fixnum) 0)
                   (fixnum? clogit)
                   (exact-integer? crc-in) (>= crc-in 0)))
         (values #f 'wire-scalar-fields-invalid))
        (else
         (let ((pcm-u8 (%hex->u8vector (:- pcm-hx :string) +byzantine-gossip-wire-max-bytes+))
               (cap-u8 (%hex->u8vector (:- cap-hx :string) +byzantine-gossip-wire-max-bytes+))
               (mac-u60 (%parse-u60-hex (:- mac-hx :string)))
               (ftoks  (%decode-feature-tokens (if (list? ftoks-r) ftoks-r '()))))
           (cond
             ((not pcm-u8)  (values #f 'wire-pcm-hex-invalid-or-oversized))
             ((not cap-u8)  (values #f 'wire-capsule-hex-invalid-or-oversized))
             ((not mac-u60) (values #f 'wire-mac-hex-invalid))
             ((not ftoks)   (values #f 'wire-feature-tokens-invalid))
             ((not (= (%compute-gossip-frame-crc32c pcm-u8 cap-u8) crc-in))
              (values #f 'wire-crc32c-mismatch))
             (else
              (let ((sexp (%parse-canonical-capsule-sexpr cap-u8)))
                (if (not sexp)
                  (values #f 'wire-capsule-sexpr-malformed)
                  (let ((magic     (list-ref sexp 0))
                        (cver      (list-ref sexp 1))
                        (src-mdl   (list-ref sexp 2))
                        (src-tier  (list-ref sexp 3))
                        (gid       (list-ref sexp 4))
                        (spec-dig  (list-ref sexp 5))
                        (ep        (list-ref sexp 6))
                        (lemmas    (list-ref sexp 7))
                        (risk-m    (list-ref sexp 8))
                        (comp?     (list-ref sexp 9))
                        (ood-clr?  (list-ref sexp 10))
                        (margin-m  (list-ref sexp 11))
                        (mu2-milli (list-ref sexp 12))
                        (recl-toks (list-ref sexp 13)))
                    (if (not (and (symbol? magic)
                                  (fixnum? cver)
                                  (string? src-mdl)
                                  (fx<= (string-length (:- src-mdl :string)) 256)
                                  (symbol? src-tier)
                                  (symbol? gid)
                                  (exact-integer? spec-dig) (>= spec-dig 0)
                                  (fixnum? ep) (fx>= (:- ep :fixnum) 0)
                                  (%valid-solved-lemmas? lemmas)
                                  (exact-integer? risk-m)
                                  (boolean? comp?)
                                  (boolean? ood-clr?)
                                  (fixnum? margin-m)
                                  (exact-integer? mu2-milli)
                                  (fixnum? recl-toks) (fx>= (:- recl-toks :fixnum) 0)))
                      (values #f 'wire-capsule-field-types-invalid)
                      (let* ((mu2-fl (fl/ (exact->inexact mu2-milli) 1000.0))
                             (cap    (make-thought-certified-lemma-capsule
                                       magic cver src-mdl src-tier gid
                                       spec-dig ep lemmas '()
                                       risk-m comp? ood-clr? margin-m
                                       mu2-fl recl-toks cap-u8 ib-bits mac-u60))
                             (env    (make-byzantine-capsule-gossip-envelope
                                       pcm-u8 cap ftoks fmask clogit)))
                        (values env 'ok))))))))))))))

(def (byzantine-gossip-envelope->wire-json (env : byzantine-capsule-gossip-envelope)) => :string
  (tl-to-json (byzantine-gossip-envelope->wire-hash env)))

(def (wire-json->byzantine-gossip-envelope (json-str : :string))
  (let ((parsed (tl-parse-json json-str)))
    (if (hash-table? parsed)
      (wire-hash->byzantine-gossip-envelope parsed)
      (values #f 'wire-json-parse-error))))

;; ============================================================================
;; 3. Portable Cross-Node CRDT State Export & Zero-Authority Wire Sync
;; ============================================================================

(def (%sparse-bitset-words (mesh : byzantine-epistemic-mesh)) => :list
  (let* ((bs (byzantine-epistemic-mesh-bitset-u32 mesh))
         (wc (byzantine-epistemic-mesh-word-count mesh)))
    (let lp ((i 0) (acc '())) => :list
      (if (fx>= i wc)
        (reverse acc)
        (let ((w (u32vector-ref bs i)))
          (if (fx= w 0)
            (lp (fx+ i 1) acc)
            (lp (fx+ i 1) (cons (hash ("word" i) ("bits" w)) acc))))))))

(def (%count-unverified-remote-bits peer-words (mesh : byzantine-epistemic-mesh)) => :fixnum
  (if (not (list? peer-words))
    0
    (let ((slot-cap (byzantine-epistemic-mesh-slot-cap mesh)))
      (let lp ((xs peer-words) (tot 0 :- :fixnum)) => :fixnum
        (if (null? xs)
          tot
          (let ((item (car xs)))
            (if (hash-table? item)
              (let ((wi (hash-get item "word"))
                    (wb (hash-get item "bits")))
                (if (and (fixnum? wi) (fx>= wi 0) (fx< (fx* wi 32) slot-cap)
                         (exact-integer? wb) (>= wb 0) (<= wb #xFFFFFFFF))
                  (let ((base (fx* wi 32)))
                    (let blp ((k 0 :- :fixnum) (cnt 0 :- :fixnum)) => :fixnum
                      (if (fx>= k 32)
                        (lp (cdr xs) (fx+ tot cnt))
                        (let ((slot (fx+ base k)))
                          (blp (fx+ k 1)
                               (if (and (fx< slot slot-cap)
                                        (not (zero? (bitwise-and wb (arithmetic-shift 1 k))))
                                        (not (byzantine-mesh-contains-fast mesh slot)))
                                 (fx+ cnt 1)
                                 cnt))))))
                  (lp (cdr xs) tot)))
              (lp (cdr xs) tot))))))))

(def (export-server-byzantine-gossip-state-hash node-opt: (node-opt #f))
  (let* ((nd     (if (byzantine-capsule-mesh-node? node-opt)
                   (:- node-opt byzantine-capsule-mesh-node)
                   (default-byzantine-gossip-mesh-node)))
         (mesh   (byzantine-capsule-mesh-node-mesh nd))
         (s-envs (byzantine-capsule-mesh-node-slot->envelope nd))
         (cap    (byzantine-epistemic-mesh-slot-cap mesh))
         (envs   '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i cap))
      (when (byzantine-mesh-contains-fast mesh i)
        (let ((ev (vector-ref s-envs i)))
          (when (byzantine-capsule-gossip-envelope? ev)
            (set! envs
              (cons (hash ("slot" i)
                          ("envelope" (byzantine-gossip-envelope->wire-hash
                                        (:- ev byzantine-capsule-gossip-envelope))))
                    envs))))))
    (hash ("wire_version"          +byzantine-gossip-wire-version+)
          ("node_id"               (byzantine-capsule-mesh-node-node-id nd))
          ("silicon_profile"       (symbol->string (byzantine-capsule-mesh-node-silicon-profile nd)))
          ("gossip_epoch"          (current-byzantine-gossip-epoch))
          ("slot_cap"              cap)
          ("admitted_bitset_count" (byzantine-mesh-popcount-fast mesh))
          ("bitset_words"          (%sparse-bitset-words mesh))
          ("envelopes"             (reverse envs)))))

;; Zero-Authority Wire Peer Sync:
;;   - Decodes and locally proof-verifies every remote wire envelope via
;;     `admit-server-gossip-capsule!` (ignoring 100% of peer votes, enforcing
;;     `<= 500 us/frame` anti-DoS clamp, reconciling Tier-C `2 * eps_hw` drift,
;;     and mirroring clear-margin L0 hits to the local `ThoughtGraphAST` pool).
;;   - NEVER sets a local CRDT bit from untrusted `bitset_words` alone: any
;;     remote bit claimed without a locally verified capsule is ignored and
;;     counted in `unverified_bits_ignored`.
(def (sync-server-byzantine-gossip-wire-state!
       peer-state-hash
       node-opt:            (node-opt            #f)
       pool-opt:            (pool-opt            #f)
       local-logit-milli:   (local-logit-milli   : :fixnum := 18412)
       local-lineage-epoch: (local-lineage-epoch : :fixnum := 0)
       eps-hw-milli:        (eps-hw-milli        : :fixnum := +tier-c-cross-silicon-eps-milli+))
  (if (not (hash-table? peer-state-hash))
    (hash ("ok" #f) ("error" "wire-sync-state-not-object"))
    (let* ((nd      (if (byzantine-capsule-mesh-node? node-opt)
                      (:- node-opt byzantine-capsule-mesh-node)
                      (default-byzantine-gossip-mesh-node)))
           (mesh    (byzantine-capsule-mesh-node-mesh nd))
           (cap     (byzantine-epistemic-mesh-slot-cap mesh))
           (envs-in (hash-get peer-state-hash "envelopes"))
           (bwords  (hash-get peer-state-hash "bitset_words"))
           (peer-id (let ((s (hash-get peer-state-hash "node_id")))
                      (if (string? s) s "unknown-peer"))))
      (cond
        ((not (list? envs-in))
         (hash ("ok" #f) ("error" "wire-sync-envelopes-not-list")))
        ((fx> (length envs-in) +byzantine-gossip-wire-max-sync-envelopes+)
         (hash ("ok" #f) ("error" "wire-sync-envelopes-exceeds-limit")))
        (else
         (let ((synced 0)
               (already-present 0)
               (rejected 0)
               (malformed 0)
               (dos-clamped 0)
               (votes-ignored 0))
           (for-each
             (lambda (entry)
               (let ((env-h (if (and (hash-table? entry) (hash-key? entry "envelope"))
                              (hash-get entry "envelope")
                              entry)))
                 (let-values (((env reason) (wire-hash->byzantine-gossip-envelope env-h)))
                   (if (not env)
                     (begin
                       (set! malformed (fx+ malformed 1))
                       (set! rejected (fx+ rejected 1)))
                     (let* ((ev (:- env byzantine-capsule-gossip-envelope))
                            (cp (byzantine-capsule-gossip-envelope-capsule ev))
                            (dig (byzantine-mesh-digest-bytes
                                   (thought-certified-lemma-capsule-serialized-bytes cp)))
                            (slot (byzantine-mesh-digest->slot mesh dig)))
                       (if (byzantine-mesh-contains-fast mesh slot)
                         (set! already-present (fx+ already-present 1))
                         (let ((out (admit-server-gossip-capsule!
                                      ev
                                      node-opt: nd
                                      pool-opt: pool-opt
                                      local-logit-milli: local-logit-milli
                                      local-lineage-epoch: local-lineage-epoch
                                      eps-hw-milli: eps-hw-milli)))
                           (set! votes-ignored
                             (fxmax votes-ignored
                                    (byzantine-capsule-admit-outcome-votes-ignored out)))
                           (if (byzantine-capsule-admit-outcome-admitted? out)
                             (set! synced (fx+ synced 1))
                             (begin
                               (set! rejected (fx+ rejected 1))
                               (when (eq? (byzantine-capsule-admit-outcome-status out)
                                          'dos-budget-clamped)
                                 (set! dos-clamped (fx+ dos-clamped 1))))))))))))
             envs-in)
           (let* ((local-pop  (byzantine-mesh-popcount-fast mesh))
                  (unverified (%count-unverified-remote-bits bwords mesh))
                  (converged? (and (fx= rejected 0) (fx= unverified 0))))
             (when (and converged? (fx> synced 0))
               (record-server-byzantine-gossip-wire-sync-join!))
             (hash ("ok"                      #t)
                   ("peer_node_id"            peer-id)
                   ("capsules_synced"         synced)
                   ("already_present"         already-present)
                   ("capsules_rejected"       rejected)
                   ("malformed_envelopes"     malformed)
                   ("dos_clamped"             dos-clamped)
                   ("unverified_bits_ignored" unverified)
                   ("dst_admitted_count"      local-pop)
                   ("bitsets_converged"       converged?)
                   ("vsync_headroom_us"       (byzantine-mesh-vsync-headroom-us mesh))
                   ("gossip_epoch"            (current-byzantine-gossip-epoch))))))))))

;; ============================================================================
;; 4. Composable Zero-Mutex HTTP Route Dispatcher (`/v1/emmu/gossip/*`)
;; ============================================================================

(def (%gossip-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%parse-json-obj (body : :string))
  (let ((v (tl-parse-json body)))
    (and (hash-table? v) v)))

(def (%admit-status->http-code (admitted? : :boolean) (status : :symbol)) => :fixnum
  (cond
    (admitted? 200)
    ((eq? status 'dos-budget-clamped) 429)
    ((or (eq? status 'cap-exceeded) (eq? status 'stale-revocation-epoch)) 403)
    (else 422)))

(def (reset-byzantine-gossip-wire-serving!) => :void
  (reset-default-byzantine-gossip-mesh-node!)
  (reset-byzantine-gossip-serving-telemetry!)
  (void))

(def (dispatch-byzantine-gossip-wire-route
       (method : :string)
       (path   : :string)
       (body   : :string)
       firewall-quarantined?-fn: (fw-quarantined? #f)
       node-opt:                 (node-opt #f)
       pool-opt:                 (pool-opt #f))
  (cond
    ;; 1. Begin a fresh 120Hz VSync verification frame
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/frame"))
     (let ((j (%parse-json-obj body)))
       (if (not j)
         (%gossip-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((fg-us (rc-opt-exact-int j "fg_slice_us" 1200 0 +BPM-VSYNC-FRAME-US+)))
           (if (eq? fg-us 'invalid)
             (%gossip-json-resp #f 400 (hash ("error" "invalid-fg-slice-us")))
             (let ((hr (begin-server-byzantine-gossip-frame! fg-us node-opt: node-opt)))
               (%gossip-json-resp #t 200
                 (hash ("fg_slice_us" fg-us)
                       ("vsync_headroom_us" hr)
                       ("gossip_epoch" (current-byzantine-gossip-epoch))))))))))

    ;; 2. Admit a wire-serialized remote peer proof-carrying capsule envelope
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/admit"))
     (let ((j (%parse-json-obj body)))
       (if (not j)
         (%gossip-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant   (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+))
               (loc-log  (rc-opt-exact-int j "local_logit_milli" 18412 -1000000 1000000))
               (loc-ep   (rc-opt-exact-int j "local_lineage_epoch" 0 0 +rc-max-u32+))
               (eps-hw   (rc-opt-exact-int j "eps_hw_milli" +tier-c-cross-silicon-eps-milli+ 0 10000))
               (env-h    (if (hash-key? j "envelope") (hash-get j "envelope") j)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%gossip-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%gossip-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             ((or (eq? loc-log 'invalid) (eq? loc-ep 'invalid) (eq? eps-hw 'invalid))
              (%gossip-json-resp #f 400 (hash ("error" "invalid-admit-parameters"))))
             (else
              (let-values (((env reason) (wire-hash->byzantine-gossip-envelope env-h)))
                (if (not env)
                  (%gossip-json-resp #f 400
                    (hash ("admitted" #f)
                          ("error" (symbol->string reason))))
                  (let* ((out    (admit-server-gossip-capsule!
                                   (:- env byzantine-capsule-gossip-envelope)
                                   node-opt: node-opt
                                   pool-opt: pool-opt
                                   local-logit-milli: loc-log
                                   local-lineage-epoch: loc-ep
                                   eps-hw-milli: eps-hw))
                         (ok?    (byzantine-capsule-admit-outcome-admitted? out))
                         (st     (byzantine-capsule-admit-outcome-status out))
                         (code   (%admit-status->http-code ok? st)))
                    (%gossip-json-resp ok? code
                      (hash ("admitted"          ok?)
                            ("status"            (symbol->string st))
                            ("tier_c_route"      (symbol->string (byzantine-capsule-admit-outcome-tier-c-route out)))
                            ("mesh_slot"         (byzantine-capsule-admit-outcome-mesh-slot out))
                            ("fwht_slot"         (byzantine-capsule-admit-outcome-fwht-slot out))
                            ("vsync_headroom_us" (byzantine-capsule-admit-outcome-vsync-headroom-us out))
                            ("votes_ignored"     (byzantine-capsule-admit-outcome-votes-ignored out))
                            ("gossip_epoch"      (current-byzantine-gossip-epoch)))))))))))))

    ;; 3. Export portable wire CRDT bitset + admitted capsule envelopes
    ((and (string=? method "GET") (string=? path "/v1/emmu/gossip/state"))
     (%gossip-json-resp #t 200 (export-server-byzantine-gossip-state-hash node-opt: node-opt)))

    ;; 4. Zero-authority wire CRDT peer sync (never trusts unverified remote bits)
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/sync"))
     (let ((j (%parse-json-obj body)))
       (if (not j)
         (%gossip-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant  (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+))
               (loc-log (rc-opt-exact-int j "local_logit_milli" 18412 -1000000 1000000))
               (loc-ep  (rc-opt-exact-int j "local_lineage_epoch" 0 0 +rc-max-u32+))
               (eps-hw  (rc-opt-exact-int j "eps_hw_milli" +tier-c-cross-silicon-eps-milli+ 0 10000)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%gossip-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%gossip-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             ((or (eq? loc-log 'invalid) (eq? loc-ep 'invalid) (eq? eps-hw 'invalid))
              (%gossip-json-resp #f 400 (hash ("error" "invalid-sync-parameters"))))
             (else
              (let ((res (sync-server-byzantine-gossip-wire-state!
                           j
                           node-opt: node-opt
                           pool-opt: pool-opt
                           local-logit-milli: loc-log
                           local-lineage-epoch: loc-ep
                           eps-hw-milli: eps-hw)))
                (%gossip-json-resp (eq? (hash-get res "ok") #t)
                                   (if (eq? (hash-get res "ok") #t) 200 400)
                                   res))))))))

    ;; 5. Coupled 44-bit bi-temporal revocation epoch + causal-cone purge
    ((and (string=? method "POST") (string=? path "/v1/emmu/gossip/revoke"))
     (let ((j (%parse-json-obj body)))
       (if (not j)
         (%gossip-json-resp #f 400 (hash ("error" "invalid-json-body")))
         (let ((tenant (rc-opt-exact-int j "tenant_domain" 1 0 +rc-max-u32+))
               (mask   (rc-opt-exact-int j "dirty_cone_mask" #b1111 0 +rc-max-u32+))
               (purge  (if (hash-key? j "purge_bitset")
                         (let ((v (hash-get j "purge_bitset")))
                           (if (boolean? v) v 'invalid))
                         #t)))
           (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%gossip-json-resp #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%gossip-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             ((or (eq? mask 'invalid) (eq? purge 'invalid))
              (%gossip-json-resp #f 400 (hash ("error" "invalid-revoke-parameters"))))
             (else
              (let-values (((new-ep rev-slots)
                            (revoke-server-byzantine-gossip-epoch!
                              mask purge-bitset?: purge
                              node-opt: node-opt pool-opt: pool-opt)))
                (%gossip-json-resp #t 200
                  (hash ("new_epoch" new-ep)
                        ("dirty_cone_mask" mask)
                        ("purge_bitset" purge)
                        ("revoked_slots" rev-slots))))))))))

    ;; 6. Live 128B `still`-slab Byzantine Gossip telemetry
    ((and (string=? method "GET") (string=? path "/v1/emmu/gossip/metrics"))
     (%gossip-json-resp #t 200 (byzantine-gossip-serving-telemetry-hash)))

    (else #f)))
