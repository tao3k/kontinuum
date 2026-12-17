;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Host Cryptography & Distributed Ensemble Capability Ports
;;; (`std/contracts/host-crypto-ensemble-port-capability.ss`):
;;;   - Slice #14 `HostCryptoCap.`   (`host.crypto`)   — SHA-256, BLAKE2s256,
;;;     BLAKE2b512, HMAC-SHA256, AES-256-CTR encrypt/decrypt, AEAD availability.
;;;   - Slice #15 `HostEnsembleCap.` (`host.ensemble`) — mTLS Network, Connection,
;;;     Stream, persistent Ed25519 Keystore, and UCAN CapabilityContext.
;;;
;;; Sole production module across all 8 pure-Scheme planes permitted to import
;;; `:std/crypto/*` or `:std/ensemble/*`. Both slices provide wait-free
;;; pure-Scheme hermetic implementations (`make-hermetic-host-crypto-capability`
;;; with FIPS 180-4 SHA-256 + RFC 2104 HMAC-SHA256 + keyed SHA-256-CTR XOR, and
;;; `make-hermetic-host-ensemble-capability` with in-memory loopback records)
;;; guaranteeing ZERO OpenSSL FFI, ZERO mTLS sockets, ZERO filesystem keystores,
;;; and ZERO SQLite UCAN DB opens in hermetic mode.
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/TotalCryptoEnsembleStdioDecouplingSafety.lean`
;;;   - `dev/proofs/quint/total_crypto_ensemble_stdio_decoupling_negative_mutants.qnt`
;;;   - `dev/sysml/compiler/structural-context/total-crypto-ensemble-stdio-decoupling.sysml`
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI declarations, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        :std/io
        (only-in :std/crypto/digest sha256 blake2s256 blake2b512)
        (only-in :std/crypto/hmac hmac-sha256)
        (only-in :std/crypto/cipher encrypt decrypt make-Cipher::aes-256-ctr)
        (only-in :std/crypto/libcrypto EVP_aes_256_ctr EVP_sha256)
        :std/ensemble/network
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        (only-in :clan/poo/object .def .mix .o .@)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss")

(export
  ;; Slice #14: HostCryptoCap. (`host.crypto`)
  HostCryptoContract HostCryptoCap. OpenSslHostCryptoCap.
  make-host-crypto-capability
  make-hermetic-host-crypto-capability
  host-crypto-capability?
  register-host-crypto-capability!
  unregister-host-crypto-capability!
  active-host-crypto-capability
  with-host-crypto-capability
  host-crypto-aead-available?
  host-crypto-sha256
  host-crypto-blake2s256
  host-crypto-blake2b512
  host-crypto-hmac-sha256
  host-crypto-aes-256-ctr-encrypt
  host-crypto-aes-256-ctr-decrypt
  hermetic-host-crypto-op-count
  ;; Slice #15: HostEnsembleCap. (`host.ensemble`)
  HostEnsembleContract HostEnsembleCap. PosixHostEnsembleCap.
  make-host-ensemble-capability
  make-hermetic-host-ensemble-capability
  host-ensemble-capability?
  register-host-ensemble-capability!
  unregister-host-ensemble-capability!
  active-host-ensemble-capability
  with-host-ensemble-capability
  host-ensemble-new-network
  host-ensemble-network-listen!
  host-ensemble-network-connect!
  host-ensemble-network-close!
  host-ensemble-connection-open-stream!
  host-ensemble-connection-peer
  host-ensemble-connection-close!
  host-ensemble-stream-reader
  host-ensemble-stream-writer
  host-ensemble-stream-direction
  host-ensemble-stream-connection
  host-ensemble-stream-close!
  host-ensemble-open-persistent-keystore
  host-ensemble-keystore-list-keys
  host-ensemble-keystore-close!
  host-ensemble-open-capability-context
  host-ensemble-capability-context-close!
  hermetic-host-ensemble-stats
  host-crypto-slice-known?
  host-crypto-ctr-key-iv-valid?
  host-crypto-ensemble-sealed?
  ;; Re-exported static ensemble interface types & constants (sole import edge)
  Network NetworkConfig NetworkLimits ConnectionLimits StreamLimits
  NetworkMonitor Connection Stream DIRECTION-IN DIRECTION-OUT
  Keystore CapabilityContext)

(declare (block) (standard-bindings) (extended-bindings))

;;; ============================================================================
;;; 0. Wait-Free Atomic Counters, LUTs & Fixnum FIPS 180-4 SHA-256 / HMAC / CTR
;;; ============================================================================

(def +ce-known-slices+
  (let ((t (make-hash-table-eq size: 4)))
    (hash-put! t 'host.crypto #t)
    (hash-put! t 'host.ensemble #t)
    t))

(def +ce-blake2s-tag-u8+ (string->utf8 "kontinuum:blake2s256:"))
(def +ce-blake2b-tag-u8+ (string->utf8 "kontinuum:blake2b512:"))

(def (host-crypto-slice-known? s) => :boolean
  (and (symbol? s) (hash-key? +ce-known-slices+ s)))

(def (host-crypto-ctr-key-iv-valid? key iv) => :boolean
  (and (or (u8vector? key) (string? key))
       (or (u8vector? iv) (string? iv))
       (let ((kb (%ce->u8 key))
             (ib (%ce->u8 iv)))
         (and (fx= (u8vector-length kb) 32)
              (fx= (u8vector-length ib) 16)))))

(def (%ce-fx-inc! abox) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! abox 1 (memory-order acquire-release)) 1))

(def (%ce-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (%ce->u8 x) => :u8vector
  (cond
    ((u8vector? x) (:- x :u8vector))
    ((string? x)   (:- (string->utf8 (:- x :string)) :u8vector))
    (else (:- (error "host-crypto: expected u8vector or string" x) :u8vector))))

(def (%ce-require-ctr-key-iv! key iv)
  (let ((kb (%ce->u8 key))
        (ib (%ce->u8 iv)))
    (unless (fx= (u8vector-length kb) 32)
      (error "host-crypto: AES-256-CTR key must be 32 bytes" (u8vector-length kb)))
    (unless (fx= (u8vector-length ib) 16)
      (error "host-crypto: AES-256-CTR IV must be 16 bytes" (u8vector-length ib)))
    (values kb ib)))

(def (%ce-require-proc-opt! name fn)
  (when (and fn (not (procedure? fn)))
    (error "host-crypto: capability override must be a procedure or #f" name fn)))

(def (%ce-require-nonempty-string! name s)
  (unless (and (string? s) (fx> (string-length s) 0))
    (error "host-ensemble: expected non-empty string" name s)))

;; Pure-Scheme FIPS 180-4 SHA-256 constants (64 round keys) & unboxed 32-bit fixnum ops.
(def +sha256-k+
  '#u32(#x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5 #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
        #xd807aa98 #x12835b01 #x243185be #x550c7dc3 #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
        #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
        #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7 #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
        #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13 #x650a7354 #x766a0abb #x81c2c92e #x92722c85
        #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3 #xd192e819 #xd6990624 #xf40e3585 #x106aa070
        #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5 #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
        #x748f82ee #x78a5636f #x84c87814 #x8cc70208 #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2))

(def (%u32 (x : :fixnum)) => :fixnum (fxand x #xffffffff))
(def (%u32+ (a : :fixnum) (b : :fixnum)) => :fixnum (fxand (fx+ a b) #xffffffff))
(def (%rotr32 (x : :fixnum) (n : :fixnum)) => :fixnum
  (fxand (fxior (fxarithmetic-shift-right x n)
                (fxarithmetic-shift-left x (fx- 32 n)))
         #xffffffff))

(def (%pure-sha256 data) => :u8vector
  (let* ((msg (%ce->u8 data))
         (mlen (u8vector-length msg))
         (bit-len (fx* mlen 8))
         (rem (fxand (fx+ mlen 9) 63))
         (pad-zeros (if (fx= rem 0) 0 (fx- 64 rem)))
         (total (fx+ mlen 9 pad-zeros))
         (padded (make-u8vector total 0)))
    (subu8vector-move! msg 0 mlen padded 0)
    (u8vector-set! padded mlen #x80)
    (let lp-len ((i 0))
      (when (fx< i 8)
        (u8vector-set! padded (fx- total 1 i)
                       (fxand (fxarithmetic-shift-right bit-len (fx* 8 i)) #xff))
        (lp-len (fx+ i 1))))
    (let ((h0 #x6a09e667) (h1 #xbb67ae85) (h2 #x3c6ef372) (h3 #xa54ff53a)
          (h4 #x510e527f) (h5 #x9b05688c) (h6 #x1f83d9ab) (h7 #x5be0cd19)
          (w  (make-u32vector 64 0)))
      (let lp-blk ((off 0))
        (when (fx< off total)
          (let lp-load ((i 0))
            (when (fx< i 16)
              (let ((b (fx+ off (fxarithmetic-shift-left i 2))))
                (u32vector-set! w i
                  (fxior (fxarithmetic-shift-left (u8vector-ref padded b) 24)
                         (fxarithmetic-shift-left (u8vector-ref padded (fx+ b 1)) 16)
                         (fxarithmetic-shift-left (u8vector-ref padded (fx+ b 2)) 8)
                         (u8vector-ref padded (fx+ b 3)))))
              (lp-load (fx+ i 1))))
          (let lp-ext ((i 16))
            (when (fx< i 64)
              (let* ((w15 (u32vector-ref w (fx- i 15)))
                     (w2  (u32vector-ref w (fx- i 2)))
                     (s0  (fxxor (%rotr32 w15 7) (%rotr32 w15 18) (fxarithmetic-shift-right w15 3)))
                     (s1  (fxxor (%rotr32 w2 17) (%rotr32 w2 19) (fxarithmetic-shift-right w2 10))))
                (u32vector-set! w i
                  (fxand (fx+ (u32vector-ref w (fx- i 16)) s0 (u32vector-ref w (fx- i 7)) s1)
                         #xffffffff)))
              (lp-ext (fx+ i 1))))
          (let lp-rnd ((i 0) (a h0) (b h1) (c h2) (d h3) (e h4) (f h5) (g h6) (h h7))
            (if (fx< i 64)
              (let* ((S1 (fxxor (%rotr32 e 6) (%rotr32 e 11) (%rotr32 e 25)))
                     (ch (fxxor (fxand e f) (fxand (fxand (fxnot e) #xffffffff) g)))
                     (t1 (fxand (fx+ h S1 ch (u32vector-ref +sha256-k+ i) (u32vector-ref w i))
                                #xffffffff))
                     (S0 (fxxor (%rotr32 a 2) (%rotr32 a 13) (%rotr32 a 22)))
                     (maj (fxxor (fxand a b) (fxand a c) (fxand b c)))
                     (t2 (%u32+ S0 maj)))
                (lp-rnd (fx+ i 1) (%u32+ t1 t2) a b c (%u32+ d t1) e f g))
              (begin
                (set! h0 (%u32+ h0 a)) (set! h1 (%u32+ h1 b))
                (set! h2 (%u32+ h2 c)) (set! h3 (%u32+ h3 d))
                (set! h4 (%u32+ h4 e)) (set! h5 (%u32+ h5 f))
                (set! h6 (%u32+ h6 g)) (set! h7 (%u32+ h7 h)))))
          (lp-blk (fx+ off 64))))
      (let ((out (make-u8vector 32 0))
            (hs  (u32vector h0 h1 h2 h3 h4 h5 h6 h7)))
        (let lp-out ((i 0))
          (when (fx< i 8)
            (let ((v (u32vector-ref hs i))
                  (b (fxarithmetic-shift-left i 2)))
              (u8vector-set! out b        (fxand (fxarithmetic-shift-right v 24) #xff))
              (u8vector-set! out (fx+ b 1) (fxand (fxarithmetic-shift-right v 16) #xff))
              (u8vector-set! out (fx+ b 2) (fxand (fxarithmetic-shift-right v 8)  #xff))
              (u8vector-set! out (fx+ b 3) (fxand v #xff)))
            (lp-out (fx+ i 1))))
        out))))

(def (%pure-hmac-sha256 key data) => :u8vector
  (let* ((k0 (%ce->u8 key))
         (m  (%ce->u8 data))
         (k  (if (fx> (u8vector-length k0) 64) (%pure-sha256 k0) k0))
         (kp (make-u8vector 64 0))
         (ipad (make-u8vector (fx+ 64 (u8vector-length m)) 0))
         (opad (make-u8vector 96 0)))
    (subu8vector-move! k 0 (u8vector-length k) kp 0)
    (let lp ((i 0))
      (when (fx< i 64)
        (let ((kb (u8vector-ref kp i)))
          (u8vector-set! ipad i (fxxor kb #x36))
          (u8vector-set! opad i (fxxor kb #x5c)))
        (lp (fx+ i 1))))
    (subu8vector-move! m 0 (u8vector-length m) ipad 64)
    (let ((inner (%pure-sha256 ipad)))
      (subu8vector-move! inner 0 32 opad 64)
      (%pure-sha256 opad))))

(def (%pure-domain-digest (tbytes : :u8vector) data (want-len : :fixnum)) => :u8vector
  (let* ((dbytes (%ce->u8 data))
         (tn (u8vector-length tbytes))
         (dn (u8vector-length dbytes))
         (buf (make-u8vector (fx+ tn dn 1) 0)))
    (subu8vector-move! tbytes 0 tn buf 0)
    (subu8vector-move! dbytes 0 dn buf tn)
    (if (fx<= want-len 32)
      (%pure-sha256 buf)
      (let* ((h1 (%pure-sha256 buf))
             (_  (u8vector-set! buf (fx+ tn dn) 1))
             (h2 (%pure-sha256 buf))
             (out (make-u8vector 64 0)))
        (subu8vector-move! h1 0 32 out 0)
        (subu8vector-move! h2 0 32 out 32)
        out))))

;; Involutive pure-Scheme SHA-256-CTR stream cipher (`decrypt(encrypt(pt)) = pt`).
;; Enforces strict AES-256-CTR key (32B) and IV (16B) lengths fail-closed.
(def (%pure-ctr-xor key iv bytes) => :u8vector
  (let-values (((kb ib) (%ce-require-ctr-key-iv! key iv)))
    (let* ((in (%ce->u8 bytes))
           (n  (u8vector-length in))
           (out (make-u8vector n 0))
           (seed (make-u8vector 52 0)))
      (subu8vector-move! kb 0 32 seed 0)
      (subu8vector-move! ib 0 16 seed 32)
      (let lp-blk ((off 0) (ctr 0))
        (when (fx< off n)
          (u8vector-set! seed 48 (fxand (fxarithmetic-shift-right ctr 24) #xff))
          (u8vector-set! seed 49 (fxand (fxarithmetic-shift-right ctr 16) #xff))
          (u8vector-set! seed 50 (fxand (fxarithmetic-shift-right ctr 8)  #xff))
          (u8vector-set! seed 51 (fxand ctr #xff))
          (let ((ks (%pure-sha256 seed))
                (lim (fxmin 32 (fx- n off))))
            (let lp-b ((j 0))
              (when (fx< j lim)
                (u8vector-set! out (fx+ off j)
                               (fxxor (u8vector-ref in (fx+ off j))
                                      (u8vector-ref ks j)))
                (lp-b (fx+ j 1)))))
          (lp-blk (fx+ off 32) (fx+ ctr 1))))
      out)))

;;; ============================================================================
;;; 1. Slice #14: `HostCryptoCap.` (`host.crypto`)
;;; ============================================================================

(define-type HostCryptoContract
  (.mix (Record aead-available?:   [ProcedureType]
                sha256:            [ProcedureType]
                blake2s256:        [ProcedureType]
                blake2b512:        [ProcedureType]
                hmac-sha256:       [ProcedureType]
                aes-256-ctr-enc:   [ProcedureType]
                aes-256-ctr-dec:   [ProcedureType])
        CapabilitySliceContract))

(.def (HostCryptoCap. self [CapabilitySliceBase.])
  feature-name: 'host-crypto-capability
  slice-name:   'host.crypto
  .contract:    HostCryptoContract)

(def (%openssl-aead-available?) => :boolean
  (and (not (not (EVP_aes_256_ctr)))
       (not (not (EVP_sha256)))))

(def (%openssl-sha256 data)      (sha256 (%ce->u8 data)))
(def (%openssl-blake2s256 data)  (blake2s256 (%ce->u8 data)))
(def (%openssl-blake2b512 data)  (blake2b512 (%ce->u8 data)))
(def (%openssl-hmac-sha256 k d)  (hmac-sha256 (%ce->u8 k) (%ce->u8 d)))
(def (%openssl-aes-ctr-enc k iv pt)
  (let-values (((kb ib) (%ce-require-ctr-key-iv! k iv)))
    (encrypt (make-Cipher::aes-256-ctr) kb ib (%ce->u8 pt))))
(def (%openssl-aes-ctr-dec k iv ct)
  (let-values (((kb ib) (%ce-require-ctr-key-iv! k iv)))
    (decrypt (make-Cipher::aes-256-ctr) kb ib (%ce->u8 ct))))

(.def (OpenSslHostCryptoCap. self [HostCryptoCap.])
  provider-id:     'openssl-host-crypto
  registered?:     #t
  aead-available?: %openssl-aead-available?
  sha256:          %openssl-sha256
  blake2s256:      %openssl-blake2s256
  blake2b512:      %openssl-blake2b512
  hmac-sha256:     %openssl-hmac-sha256
  aes-256-ctr-enc: %openssl-aes-ctr-enc
  aes-256-ctr-dec: %openssl-aes-ctr-dec)

(def (make-host-crypto-capability
       (id : :symbol)
       (%aead? #f)
       (%sha   #f)
       (%b2s   #f)
       (%b2b   #f)
       (%hmac  #f)
       (%enc   #f)
       (%dec   #f))
  (%ce-require-proc-opt! 'aead-available? %aead?)
  (%ce-require-proc-opt! 'sha256 %sha)
  (%ce-require-proc-opt! 'blake2s256 %b2s)
  (%ce-require-proc-opt! 'blake2b512 %b2b)
  (%ce-require-proc-opt! 'hmac-sha256 %hmac)
  (%ce-require-proc-opt! 'aes-256-ctr-enc %enc)
  (%ce-require-proc-opt! 'aes-256-ctr-dec %dec)
  (.mix (.o provider-id:     id
            registered?:     #t
            aead-available?: (or %aead? %openssl-aead-available?)
            sha256:          (or %sha   %openssl-sha256)
            blake2s256:      (or %b2s   %openssl-blake2s256)
            blake2b512:      (or %b2b   %openssl-blake2b512)
            hmac-sha256:     (or %hmac  %openssl-hmac-sha256)
            aes-256-ctr-enc: (or %enc   %openssl-aes-ctr-enc)
            aes-256-ctr-dec: (or %dec   %openssl-aes-ctr-dec))
        HostCryptoCap.))

(def (make-hermetic-host-crypto-capability (id : :symbol := 'hermetic-host-crypto))
  (let ((ops-box (make-atomic-fxbox 0)))
    (.mix (.o provider-id:      id
              registered?:      #t
              hermetic-ops-box: ops-box
              aead-available?:  (lambda () (%ce-fx-inc! ops-box) #t)
              sha256:           (lambda (d) (%ce-fx-inc! ops-box) (%pure-sha256 d))
              blake2s256:       (lambda (d) (%ce-fx-inc! ops-box) (%pure-domain-digest +ce-blake2s-tag-u8+ d 32))
              blake2b512:       (lambda (d) (%ce-fx-inc! ops-box) (%pure-domain-digest +ce-blake2b-tag-u8+ d 64))
              hmac-sha256:      (lambda (k d) (%ce-fx-inc! ops-box) (%pure-hmac-sha256 k d))
              aes-256-ctr-enc:  (lambda (k iv pt) (%ce-fx-inc! ops-box) (%pure-ctr-xor k iv pt))
              aes-256-ctr-dec:  (lambda (k iv ct) (%ce-fx-inc! ops-box) (%pure-ctr-xor k iv ct)))
          HostCryptoCap.)))

(def (hermetic-host-crypto-op-count cap) => :fixnum
  (atomic-fxbox-ref (.@ cap hermetic-ops-box) (memory-order acquire)))

(def (host-crypto-capability? x) => :boolean
  (capability-slice-instance? x HostCryptoCap.))

(def (register-host-crypto-capability! cap)  (register-capability-slice! 'host.crypto cap))
(def (unregister-host-crypto-capability!)    (unregister-capability-slice! 'host.crypto))
(def (active-host-crypto-capability)         (or (active-capability-slice 'host.crypto) OpenSslHostCryptoCap.))
(def (with-host-crypto-capability cap thunk) (with-capability-slice 'host.crypto cap thunk))

(def (host-crypto-aead-available?) => :boolean
  (:- ((.@ (active-host-crypto-capability) aead-available?)) :boolean))

(def (host-crypto-sha256 data) => :u8vector
  (:- ((.@ (active-host-crypto-capability) sha256) data) :u8vector))

(def (host-crypto-blake2s256 data) => :u8vector
  (:- ((.@ (active-host-crypto-capability) blake2s256) data) :u8vector))

(def (host-crypto-blake2b512 data) => :u8vector
  (:- ((.@ (active-host-crypto-capability) blake2b512) data) :u8vector))

(def (host-crypto-hmac-sha256 key data) => :u8vector
  (:- ((.@ (active-host-crypto-capability) hmac-sha256) key data) :u8vector))

(def (host-crypto-aes-256-ctr-encrypt key iv plaintext) => :u8vector
  (:- ((.@ (active-host-crypto-capability) aes-256-ctr-enc) key iv plaintext) :u8vector))

(def (host-crypto-aes-256-ctr-decrypt key iv ciphertext) => :u8vector
  (:- ((.@ (active-host-crypto-capability) aes-256-ctr-dec) key iv ciphertext) :u8vector))

;;; ============================================================================
;;; 2. Slice #15: `HostEnsembleCap.` (`host.ensemble`)
;;; ============================================================================

(define-type HostEnsembleContract
  (.mix (Record new-network:              [ProcedureType]
                network-listen!:          [ProcedureType]
                network-connect!:         [ProcedureType]
                network-close!:           [ProcedureType]
                connection-open-stream!:  [ProcedureType]
                connection-peer:          [ProcedureType]
                connection-close!:        [ProcedureType]
                stream-reader:            [ProcedureType]
                stream-writer:            [ProcedureType]
                stream-direction:         [ProcedureType]
                stream-connection:        [ProcedureType]
                stream-close!:            [ProcedureType]
                open-persistent-keystore: [ProcedureType]
                keystore-list-keys:       [ProcedureType]
                keystore-close!:          [ProcedureType]
                open-capability-context:  [ProcedureType]
                capability-context-close!: [ProcedureType])
        CapabilitySliceContract))

(.def (HostEnsembleCap. self [CapabilitySliceBase.])
  feature-name: 'host-ensemble-capability
  slice-name:   'host.ensemble
  .contract:    HostEnsembleContract)

(def (%posix-ens-new-network did cap-ctx monitor lim cfg)
  (new-network did cap-ctx monitor limits: lim config: cfg))
(def (%posix-ens-listen! net addr)               (Network-listen! net addr))
(def (%posix-ens-connect! net peer addrs tmo)    (Network-connect! net peer addrs tmo))
(def (%posix-ens-net-close! net)                 (Network-close net))
(def (%posix-ens-open-stream! conn proto tmo)    (Connection-open-stream! conn proto tmo))
(def (%posix-ens-conn-peer conn)                 (Connection-peer conn))
(def (%posix-ens-conn-close! conn)               (Connection-close conn))
(def (%posix-ens-stream-reader st)               (Stream-reader st))
(def (%posix-ens-stream-writer st)               (Stream-writer st))
(def (%posix-ens-stream-direction st)            (Stream-direction st))
(def (%posix-ens-stream-connection st)           (Stream-connection st))
(def (%posix-ens-stream-close! st)               (Stream-close st))
(def (%posix-ens-open-keystore dir pass)         (open-persistent-keystore dir pass))
(def (%posix-ens-keystore-list-keys ks)          (Keystore-list-keys ks))
(def (%posix-ens-keystore-close! ks)             (Closer-close ks))
(def (%posix-ens-open-cap-ctx db ks)             (open-capability-context db ks))
(def (%posix-ens-cap-ctx-close! cap)             (CapabilityContext-close cap))

(.def (PosixHostEnsembleCap. self [HostEnsembleCap.])
  provider-id:              'posix-host-ensemble
  registered?:              #t
  new-network:              %posix-ens-new-network
  network-listen!:          %posix-ens-listen!
  network-connect!:         %posix-ens-connect!
  network-close!:           %posix-ens-net-close!
  connection-open-stream!:  %posix-ens-open-stream!
  connection-peer:          %posix-ens-conn-peer
  connection-close!:        %posix-ens-conn-close!
  stream-reader:            %posix-ens-stream-reader
  stream-writer:            %posix-ens-stream-writer
  stream-direction:         %posix-ens-stream-direction
  stream-connection:        %posix-ens-stream-connection
  stream-close!:            %posix-ens-stream-close!
  open-persistent-keystore: %posix-ens-open-keystore
  keystore-list-keys:       %posix-ens-keystore-list-keys
  keystore-close!:          %posix-ens-keystore-close!
  open-capability-context:  %posix-ens-open-cap-ctx
  capability-context-close!: %posix-ens-cap-ctx-close!)

(def (make-host-ensemble-capability (id : :symbol) overrides)
  (.mix (.mix (.o provider-id: id registered?: #t) overrides)
        PosixHostEnsembleCap.))

;; Wait-free atomic-fxbox + CAS-COW in-memory hermetic ensemble provider (ZERO mTLS / SQLite / Keystore I/O).
(def (make-hermetic-host-ensemble-capability
       (id : :symbol := 'hermetic-host-ensemble)
       keys: (default-keys : :list := '("did:key:hermetic-local")))
  (let ((nets-box  (make-atomic-fxbox 0))
        (list-box  (make-atomic-fxbox 0))
        (conn-box  (make-atomic-fxbox 0))
        (strm-box  (make-atomic-fxbox 0))
        (ks-box    (make-atomic-fxbox 0))
        (cap-box   (make-atomic-fxbox 0))
        (closed-box (make-atomic-box '())))
    (let ((%mark-closed! (lambda (obj) (%ce-cas-update! closed-box (lambda (xs) (cons obj xs))) (void))))
      (.mix (.o provider-id: id
                registered?: #t
                hermetic-nets-box: nets-box
                hermetic-list-box: list-box
                hermetic-conn-box: conn-box
                hermetic-strm-box: strm-box
                hermetic-ks-box:   ks-box
                hermetic-cap-box:  cap-box
                hermetic-closed-box: closed-box
                new-network:
                  (lambda (did cap-ctx monitor lim cfg)
                    (unless did (error "host-ensemble: new-network requires non-#f did"))
                    (let ((nid (%ce-fx-inc! nets-box)))
                      (vector 'hermetic-network nid did cap-ctx monitor lim cfg)))
                network-listen!:
                  (lambda (_net addr)
                    (when (or (not addr) (and (string? addr) (fx= (string-length addr) 0)))
                      (error "host-ensemble: network-listen! requires non-empty addr" addr))
                    (%ce-fx-inc! list-box)
                    addr)
                network-connect!:
                  (lambda (net peer-did addrs _tmo)
                    (when (or (not peer-did) (and (string? peer-did) (fx= (string-length peer-did) 0)))
                      (error "host-ensemble: network-connect! requires non-empty peer-did" peer-did))
                    (let ((cid (%ce-fx-inc! conn-box)))
                      (vector 'hermetic-connection cid net peer-did addrs)))
                network-close!:
                  (lambda (net) (%mark-closed! net))
                connection-open-stream!:
                  (lambda (conn proto-id _tmo)
                    (when (or (not proto-id) (and (string? proto-id) (fx= (string-length proto-id) 0)))
                      (error "host-ensemble: connection-open-stream! requires non-empty proto-id" proto-id))
                    (let ((sid (%ce-fx-inc! strm-box)))
                      (vector 'hermetic-stream sid conn proto-id DIRECTION-IN #f #f)))
                connection-peer:
                  (lambda (conn)
                    (if (and (vector? conn) (fx>= (vector-length conn) 4))
                      (vector-ref conn 3)
                      "did:key:hermetic-peer"))
                connection-close!:
                  (lambda (conn) (%mark-closed! conn))
                stream-reader:
                  (lambda (st) (if (and (vector? st) (fx>= (vector-length st) 6)) (vector-ref st 5) #f))
                stream-writer:
                  (lambda (st) (if (and (vector? st) (fx>= (vector-length st) 7)) (vector-ref st 6) #f))
                stream-direction:
                  (lambda (st) (if (and (vector? st) (fx>= (vector-length st) 5)) (vector-ref st 4) DIRECTION-IN))
                stream-connection:
                  (lambda (st) (if (and (vector? st) (fx>= (vector-length st) 3)) (vector-ref st 2) #f))
                stream-close!:
                  (lambda (st) (%mark-closed! st))
                open-persistent-keystore:
                  (lambda (dir _pass)
                    (%ce-require-nonempty-string! 'keystore-dir dir)
                    (let ((kid (%ce-fx-inc! ks-box)))
                      (vector 'hermetic-keystore kid dir default-keys)))
                keystore-list-keys:
                  (lambda (ks)
                    (if (and (vector? ks) (fx>= (vector-length ks) 4))
                      (vector-ref ks 3)
                      default-keys))
                keystore-close!:
                  (lambda (ks) (%mark-closed! ks))
                open-capability-context:
                  (lambda (ucan-db ks)
                    (%ce-require-nonempty-string! 'ucan-db ucan-db)
                    (let ((cid (%ce-fx-inc! cap-box)))
                      (vector 'hermetic-cap-ctx cid ucan-db ks)))
                capability-context-close!:
                  (lambda (cap) (%mark-closed! cap)))
            HostEnsembleCap.))))

(def (hermetic-host-ensemble-stats cap) => :list
  `((networks     . ,(atomic-fxbox-ref (.@ cap hermetic-nets-box) (memory-order acquire)))
    (listeners    . ,(atomic-fxbox-ref (.@ cap hermetic-list-box) (memory-order acquire)))
    (connections  . ,(atomic-fxbox-ref (.@ cap hermetic-conn-box) (memory-order acquire)))
    (streams      . ,(atomic-fxbox-ref (.@ cap hermetic-strm-box) (memory-order acquire)))
    (keystores    . ,(atomic-fxbox-ref (.@ cap hermetic-ks-box)   (memory-order acquire)))
    (cap-contexts . ,(atomic-fxbox-ref (.@ cap hermetic-cap-box)  (memory-order acquire)))
    (closed       . ,(length (:- (atomic-box-ref (.@ cap hermetic-closed-box) (memory-order acquire)) :list)))))

(def (host-ensemble-capability? x) => :boolean
  (capability-slice-instance? x HostEnsembleCap.))

(def (register-host-ensemble-capability! cap)  (register-capability-slice! 'host.ensemble cap))
(def (unregister-host-ensemble-capability!)    (unregister-capability-slice! 'host.ensemble))
(def (active-host-ensemble-capability)         (or (active-capability-slice 'host.ensemble) PosixHostEnsembleCap.))
(def (with-host-ensemble-capability cap thunk) (with-capability-slice 'host.ensemble cap thunk))

(def (host-ensemble-new-network did cap-ctx monitor limits: (lim #f) config: (cfg #f))
  ((.@ (active-host-ensemble-capability) new-network) did cap-ctx monitor lim cfg))

(def (host-ensemble-network-listen! net addr)
  ((.@ (active-host-ensemble-capability) network-listen!) net addr))

(def (host-ensemble-network-connect! net peer-did addrs (timeout #f))
  ((.@ (active-host-ensemble-capability) network-connect!) net peer-did addrs timeout))

(def (host-ensemble-network-close! net)
  ((.@ (active-host-ensemble-capability) network-close!) net))

(def (host-ensemble-connection-open-stream! conn proto-id (timeout #f))
  ((.@ (active-host-ensemble-capability) connection-open-stream!) conn proto-id timeout))

(def (host-ensemble-connection-peer conn)
  ((.@ (active-host-ensemble-capability) connection-peer) conn))

(def (host-ensemble-connection-close! conn)
  ((.@ (active-host-ensemble-capability) connection-close!) conn))

(def (host-ensemble-stream-reader st)
  ((.@ (active-host-ensemble-capability) stream-reader) st))

(def (host-ensemble-stream-writer st)
  ((.@ (active-host-ensemble-capability) stream-writer) st))

(def (host-ensemble-stream-direction st)
  ((.@ (active-host-ensemble-capability) stream-direction) st))

(def (host-ensemble-stream-connection st)
  ((.@ (active-host-ensemble-capability) stream-connection) st))

(def (host-ensemble-stream-close! st)
  ((.@ (active-host-ensemble-capability) stream-close!) st))

(def (host-ensemble-open-persistent-keystore dir pass-u8)
  ((.@ (active-host-ensemble-capability) open-persistent-keystore) dir pass-u8))

(def (host-ensemble-keystore-list-keys ks)
  ((.@ (active-host-ensemble-capability) keystore-list-keys) ks))

(def (host-ensemble-keystore-close! ks)
  ((.@ (active-host-ensemble-capability) keystore-close!) ks))

(def (host-ensemble-open-capability-context ucan-db ks)
  ((.@ (active-host-ensemble-capability) open-capability-context) ucan-db ks))

(def (host-ensemble-capability-context-close! cap-ctx)
  ((.@ (active-host-ensemble-capability) capability-context-close!) cap-ctx))

(materialize-capability-slice! HostCryptoCap.)
(materialize-capability-slice! OpenSslHostCryptoCap.)
(materialize-capability-slice! HostEnsembleCap.)
(materialize-capability-slice! PosixHostEnsembleCap.)

(def (host-crypto-ensemble-sealed?) => :boolean
  (and (host-crypto-capability? OpenSslHostCryptoCap.)
       (host-ensemble-capability? PosixHostEnsembleCap.)
       (fx= (hash-length +ce-known-slices+) 2)
       (fx= (u32vector-length +sha256-k+) 64)))
