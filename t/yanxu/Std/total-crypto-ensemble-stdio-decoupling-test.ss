;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Unit & Property Regression Suite for 15-Slice Total Physical-World
;;; Decoupling (Slices #14 `host.crypto`, #15 `host.ensemble`, Full #13
;;; `host.console` fd 0/1/2 mediation, and #6 `host.storage` binary readers).

(import :std/test
        :std/encoding/hex
        :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
        :tao3k/kontinuum/std/contracts/host-console-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-wire
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host)

(export total-crypto-ensemble-stdio-decoupling-test)

(def total-crypto-ensemble-stdio-decoupling-test
  (test-suite "15-slice total physical-world crypto, ensemble, binary-storage & stdio decoupling"

    (test-case "Slice #14 HostCryptoCap: pure-Scheme FIPS 180-4 SHA-256 & RFC 2104 HMAC-SHA256 match OpenSSL bit-for-bit"
      (let ((hcap (make-hermetic-host-crypto-capability)))
        (check (host-crypto-capability? OpenSslHostCryptoCap.) => #t)
        (check (host-crypto-capability? hcap) => #t)
        (check (host-crypto-aead-available?) => #t)
        ;; NIST FIPS 180-4 vectors: "" and "abc" and 2-block message
        (let ((vectors '("" "abc" "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
                         "kontinuum-pure-scheme-15-slice-hermetic-zero-escape-boundary")))
          (for-each
            (lambda (msg)
              (let ((openssl-h (host-crypto-sha256 msg))
                    (hermetic-h (with-host-crypto-capability hcap (lambda () (host-crypto-sha256 msg)))))
                (check (u8vector-length hermetic-h) => 32)
                (check (hex-encode hermetic-h) => (hex-encode openssl-h))))
            vectors)
          ;; Exact NIST "abc" digest
          (check (hex-encode (with-host-crypto-capability hcap (lambda () (sha256 "abc"))))
                 => "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
          ;; RFC 2104 HMAC-SHA256 parity with OpenSSL (short key, exact block key, >64B key)
          (for-each
            (lambda (k)
              (let ((o-mac (host-crypto-hmac-sha256 k "kontinuum-frame-payload"))
                    (h-mac (with-host-crypto-capability hcap
                             (lambda () (host-crypto-hmac-sha256 k "kontinuum-frame-payload")))))
                (check (hex-encode h-mac) => (hex-encode o-mac))))
            (list (string->utf8 "key")
                  (make-u8vector 32 #x5a)
                  (make-u8vector 80 #xab))))
        (check (> (hermetic-host-crypto-op-count hcap) 0) => #t)))

    (test-case "Slice #14 HostCryptoCap: AES-256-CTR roundtrip involution in OpenSSL & hermetic modes + offheap-tcp-wire"
      (let* ((hcap (make-hermetic-host-crypto-capability))
             (key  (make-u8vector 32 #x37))
             (iv   (make-u8vector 16 #x19))
             (pt   (string->utf8 "Zero-escape 15-slice pure-Scheme cryptographic frame payload 0123456789ABCDEF")))
        ;; OpenSSL roundtrip
        (let* ((ct (host-crypto-aes-256-ctr-encrypt key iv pt))
               (rt (host-crypto-aes-256-ctr-decrypt key iv ct)))
          (check (not (equal? ct pt)) => #t)
          (check rt => pt))
        ;; Hermetic pure-Scheme CTR roundtrip + wire subkeys & tags + hash-ops blake2
        (with-host-crypto-capability hcap
          (lambda ()
            (check (tcp-aead-available?) => #t)
            (let* ((ct (host-crypto-aes-256-ctr-encrypt key iv pt))
                   (rt (host-crypto-aes-256-ctr-decrypt key iv ct)))
              (check (not (equal? ct pt)) => #t)
              (check rt => pt))
            (let-values (((k-enc k-mac) (tcp-derive-subkeys key)))
              (check (u8vector-length k-enc) => 32)
              (check (u8vector-length k-mac) => 32)
              (let ((tag (tcp-compute-frame-tag k-mac (make-u8vector 40 1) iv pt)))
                (check (u8vector-length tag) => 32)))
            (check (u8vector-length (blake2s256 "blake2s-hermetic")) => 32)
            (check (u8vector-length (blake2b512 "blake2b-hermetic")) => 64)))
        ;; LIFO unwind restored OpenSslHostCryptoCap.
        (check (eq? (active-host-crypto-capability) OpenSslHostCryptoCap.) => #t)))

    (test-case "Slice #15 HostEnsembleCap: full hermetic keystore, UCAN context, and ensemble-actor-host lifecycle"
      (let ((ecap (make-hermetic-host-ensemble-capability
                    keys: '("did:key:zHermeticNodeA" "did:key:zHermeticNodeB"))))
        (check (host-ensemble-capability? PosixHostEnsembleCap.) => #t)
        (check (host-ensemble-capability? ecap) => #t)
        (with-host-ensemble-capability ecap
          (lambda ()
            (let* ((ks   (host-ensemble-open-persistent-keystore "/vfs/ks" (string->utf8 "pass")))
                   (keys (host-ensemble-keystore-list-keys ks))
                   (cap  (host-ensemble-open-capability-context "/vfs/ucan.db" ks))
                   (eh   (open-ensemble-actor-host (car keys) cap))
                   (addr (host-transport-string->address "inet4:127.0.0.1:19420"))
                   (bnd  (ensemble-host-listen! eh addr))
                   (dls  (ensemble-host-listen-data! eh addr 2)))
              (check (car keys) => "did:key:zHermeticNodeA")
              (check (host-transport-address->string bnd) => "inet4:127.0.0.1:19420")
              (check (length dls) => 2)
              (ensemble-host-close! eh)
              (host-ensemble-capability-context-close! cap)
              (host-ensemble-keystore-close! ks))))
        (let ((st (hermetic-host-ensemble-stats ecap)))
          (check (cdr (assq 'keystores st)) => 1)
          (check (cdr (assq 'cap-contexts st)) => 1)
          (check (cdr (assq 'networks st)) => 3)   ;; 1 control + 2 data lane networks
          (check (cdr (assq 'listeners st)) => 3)
          (check (>= (cdr (assq 'closed st)) 5) => #t))
        ;; LIFO unwind restored PosixHostEnsembleCap.
        (check (eq? (active-host-ensemble-capability) PosixHostEnsembleCap.) => #t)))

    (test-case "Slice #13 HostConsoleCap: full fd 0/1/2 hermetic displayln, display, flush, and FIFO read-line"
      (let ((ccap (make-hermetic-host-console-capability
                    stdin-lines: '("status" "quit"))))
        (with-host-console-capability ccap
          (lambda ()
            (host-console-display "prompt> ")
            (host-console-displayln "line-" 1 " ok")
            (host-console-flush-stdout!)
            (check (host-console-read-line) => "status")
            (check (host-console-read-line) => "quit")
            (check (eof-object? (host-console-read-line)) => #t)))
        (check (hermetic-host-console-stdout-text ccap) => "prompt> line-1 ok\n")
        (check (hermetic-host-console-stderr-text ccap) => "")))

    (test-case "Slice #6 HostStorageCap: binary-cursor-ops read-file-u8-prefix & read-file-u8-all run 100% hermetically"
      (let* ((payload (u8vector #x47 #x47 #x55 #x46 #x03 #x00 #x00 #x00 #xAA #xBB))
             (scap (make-hermetic-host-storage-capability
                     `(("/vfs/model.gguf" . ,payload)))))
        (with-host-storage-capability scap
          (lambda ()
            (check (read-file-u8-prefix "/vfs/model.gguf" 4) => (u8vector #x47 #x47 #x55 #x46))
            (check (read-file-u8-all "/vfs/model.gguf") => payload)))))))
