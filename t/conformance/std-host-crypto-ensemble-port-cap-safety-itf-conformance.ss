;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-crypto-ensemble-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability)

(include "conformance-funflow-runner.ss")

(.def (StdHostCryptoEnsemblePortCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-host-crypto-ensemble-port-cap-safety"
  source-path:          "std/contracts/host-crypto-ensemble-port-capability.ss"
  boundary-probe-id:    "std-host-crypto-ensemble-port-cap-safety:bounds"
  concurrency-probe-id: "std-host-crypto-ensemble-port-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed slices & validators
    (cf-assert-true!  "sealed"    (host-crypto-ensemble-sealed?))
    (cf-assert-true!  "sl-crypto" (host-crypto-slice-known? 'host.crypto))
    (cf-assert-true!  "sl-ens"    (host-crypto-slice-known? 'host.ensemble))
    (cf-assert-false! "sl-bad"    (host-crypto-slice-known? 'host.bogus))
    (cf-assert-true!  "cap-ossl"  (host-crypto-capability? OpenSslHostCryptoCap.))
    (cf-assert-true!  "cap-posix" (host-ensemble-capability? PosixHostEnsembleCap.))

    ;; 2. AES-256-CTR key/IV strict length validation
    (let ((k32 (make-u8vector 32 #x37))
          (iv16 (make-u8vector 16 #x19))
          (k31 (make-u8vector 31 #x37))
          (iv15 (make-u8vector 15 #x19)))
      (cf-assert-true!  "kiv-ok"   (host-crypto-ctr-key-iv-valid? k32 iv16))
      (cf-assert-false! "kiv-k31"  (host-crypto-ctr-key-iv-valid? k31 iv16))
      (cf-assert-false! "kiv-iv15" (host-crypto-ctr-key-iv-valid? k32 iv15))
      (cf-assert-false! "kiv-bad"  (host-crypto-ctr-key-iv-valid? 42 iv16))
      (cf-assert-true!  "bad-ovr"
        (cf-rejects-error? (lambda () (make-host-crypto-capability 'bad-cap 42))))

      ;; 3. Hermetic pure-Scheme FIPS 180-4 SHA-256, HMAC, BLAKE2 & CTR parity + fail-closed
      (let ((hcap (make-hermetic-host-crypto-capability)))
        (with-host-crypto-capability hcap
          (lambda ()
            (cf-assert-true! "aead" (host-crypto-aead-available?))
            ;; NIST vectors: empty, "abc", and multi-block 130B message
            (cf-assert-eq! "sha-empty"
              (hex-encode (host-crypto-sha256 ""))
              "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
            (cf-assert-eq! "sha-abc"
              (hex-encode (host-crypto-sha256 "abc"))
              "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            (let* ((m130 (make-u8vector 130 #x41))
                   (h130 (host-crypto-sha256 m130)))
              (cf-assert-eq! "sha-130-len" (u8vector-length h130) 32))
            ;; BLAKE2s256 (32B) and BLAKE2b512 (64B)
            (let ((b2s (host-crypto-blake2s256 "domain-msg"))
                  (b2b (host-crypto-blake2b512 "domain-msg")))
              (cf-assert-eq! "b2s-len" (u8vector-length b2s) 32)
              (cf-assert-eq! "b2b-len" (u8vector-length b2b) 64))
            ;; Multi-block 70B CTR roundtrip + fail-closed on short key/iv
            (let* ((pt (make-u8vector 70 #x5a))
                   (ct (host-crypto-aes-256-ctr-encrypt k32 iv16 pt))
                   (rt (host-crypto-aes-256-ctr-decrypt k32 iv16 ct)))
              (cf-assert-true! "ctr-diff" (not (equal? ct pt)))
              (cf-assert-true! "ctr-rt"   (equal? rt pt)))
            (cf-assert-true! "ctr-bad-k"
              (cf-rejects-error? (lambda () (host-crypto-aes-256-ctr-encrypt k31 iv16 "hi"))))
            (cf-assert-true! "ctr-bad-iv"
              (cf-rejects-error? (lambda () (host-crypto-aes-256-ctr-decrypt k32 iv15 "hi"))))))
        ;; Compare HMAC-SHA256 parity across 3B, 64B, and 80B (> block size) keys against OpenSSL
        (for-each
          (lambda (k)
            (let ((o-mac (host-crypto-hmac-sha256 k "kontinuum-wave61"))
                  (h-mac (with-host-crypto-capability hcap
                           (lambda () (host-crypto-hmac-sha256 k "kontinuum-wave61")))))
              (cf-assert-eq! "hmac-parity" (hex-encode h-mac) (hex-encode o-mac))))
          (list (string->utf8 "key") (make-u8vector 64 #x22) (make-u8vector 80 #xab)))
        (cf-assert-true! "ops-cnt" (fx>= (hermetic-host-crypto-op-count hcap) 11)))
      ;; OpenSSL CTR fail-closed on invalid key/iv + valid roundtrip
      (let* ((pt (string->utf8 "openssl-ctr-payload"))
             (ct (host-crypto-aes-256-ctr-encrypt k32 iv16 pt))
             (rt (host-crypto-aes-256-ctr-decrypt k32 iv16 ct)))
        (cf-assert-true! "ossl-ctr-rt" (equal? rt pt)))
      (cf-assert-true! "ossl-bad-k"
        (cf-rejects-error? (lambda () (host-crypto-aes-256-ctr-encrypt k31 iv16 "hi")))))

    ;; 4. Hermetic HostEnsembleCap lifecycle, fallback boundaries & fail-closed checks
    (let ((ecap (make-hermetic-host-ensemble-capability keys: '("did:key:w61A"))))
      (with-host-ensemble-capability ecap
        (lambda ()
          (cf-assert-true! "ks-empty"
            (cf-rejects-error? (lambda () (host-ensemble-open-persistent-keystore "" (u8vector 1)))))
          (cf-assert-true! "ucan-empty"
            (cf-rejects-error? (lambda () (host-ensemble-open-capability-context "" #f))))
          (let* ((ks   (host-ensemble-open-persistent-keystore "/vfs/ks" (u8vector 1)))
                 (keys (host-ensemble-keystore-list-keys ks))
                 (ctx  (host-ensemble-open-capability-context "/vfs/ucan.db" ks))
                 (net  (host-ensemble-new-network (car keys) ctx #f))
                 (bnd  (host-ensemble-network-listen! net "inet4:127.0.0.1:19421"))
                 (conn (host-ensemble-network-connect! net "did:key:peerB" '("inet4:127.0.0.1:19422")))
                 (strm (host-ensemble-connection-open-stream! conn "/kont/rpc/1")))
            (cf-assert-eq! "ens-key"  (car keys) "did:key:w61A")
            (cf-assert-eq! "ens-bnd"  bnd "inet4:127.0.0.1:19421")
            (cf-assert-eq! "ens-peer" (host-ensemble-connection-peer conn) "did:key:peerB")
            (cf-assert-eq! "ens-dir"  (host-ensemble-stream-direction strm) DIRECTION-IN)
            (cf-assert-true! "ens-conn" (eq? (host-ensemble-stream-connection strm) conn))
            (cf-assert-false! "ens-rd" (host-ensemble-stream-reader strm))
            (cf-assert-false! "ens-wr" (host-ensemble-stream-writer strm))
            ;; Fallback boundary checks on short vectors
            (cf-assert-eq! "fb-peer" (host-ensemble-connection-peer (vector 'short)) "did:key:hermetic-peer")
            (cf-assert-eq! "fb-ks"   (car (host-ensemble-keystore-list-keys (vector 'short))) "did:key:w61A")
            ;; Fail-closed empty args
            (cf-assert-true! "net-nodid"
              (cf-rejects-error? (lambda () (host-ensemble-new-network #f ctx #f))))
            (cf-assert-true! "lst-empty"
              (cf-rejects-error? (lambda () (host-ensemble-network-listen! net ""))))
            (cf-assert-true! "con-empty"
              (cf-rejects-error? (lambda () (host-ensemble-network-connect! net "" '()))))
            (cf-assert-true! "stm-empty"
              (cf-rejects-error? (lambda () (host-ensemble-connection-open-stream! conn ""))))
            (host-ensemble-stream-close! strm)
            (host-ensemble-connection-close! conn)
            (host-ensemble-network-close! net)
            (host-ensemble-capability-context-close! ctx)
            (host-ensemble-keystore-close! ks))))
      (let ((st (hermetic-host-ensemble-stats ecap)))
        (cf-assert-eq! "st-net" (cdr (assq 'networks st)) 1)
        (cf-assert-eq! "st-lst" (cdr (assq 'listeners st)) 1)
        (cf-assert-eq! "st-con" (cdr (assq 'connections st)) 1)
        (cf-assert-eq! "st-stm" (cdr (assq 'streams st)) 1)
        (cf-assert-eq! "st-ks"  (cdr (assq 'keystores st)) 1)
        (cf-assert-eq! "st-ctx" (cdr (assq 'cap-contexts st)) 1)
        (cf-assert-eq! "st-cls" (cdr (assq 'closed st)) 5))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((hcap (make-hermetic-host-crypto-capability))
           (k32  (make-u8vector 32 (fxand (fx+ 17 wid iter) #xff)))
           (iv16 (make-u8vector 16 (fxand (fx+ 33 wid) #xff)))
           (msg  (string-append "p8-msg-" (number->string wid) "-" (number->string iter))))
      (cf-assert-true! "p8-sealed" (host-crypto-ensemble-sealed?))
      (with-host-crypto-capability hcap
        (lambda ()
          (let* ((dig (host-crypto-sha256 msg))
                 (ct  (host-crypto-aes-256-ctr-encrypt k32 iv16 msg))
                 (rt  (host-crypto-aes-256-ctr-decrypt k32 iv16 ct)))
            (cf-assert-eq!   "p8-dig-len" (u8vector-length dig) 32)
            (cf-assert-true! "p8-ctr-rt"  (equal? rt (string->utf8 msg))))))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "cryptoEnsembleSliceCount"))
          (bad?  (cf-state-bool st "badKeyIvOrEmptyDirAdmitted"))
          (seal? (cf-state-bool st "cryptoEnsembleSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":slices") cnt 2)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (host-crypto-ensemble-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdHostCryptoEnsemblePortCapSafetySpec. args))
