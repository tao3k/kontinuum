;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/transport-interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/transport-interface)

(include "conformance-funflow-runner.ss")

(.def (ReasoningEvolutionTransportInterfaceSpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-transport-interface-safety"
  source-path:          "reasoning/evolution/transport-interface.ss"
  boundary-probe-id:    "reasoning-evolution-transport-interface-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-transport-interface-safety:p8-storm"
  attack-probe-id:      "reasoning-evolution-transport-interface-safety:attack:bad-slab-or-span-oob"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sid  (cf-jint (cf-jref st "streamId")))
           (blk  (cf-jint (cf-jref st "blockIdx")))
           (off  (cf-jint (cf-jref st "spanOff")))
           (len  (cf-jint (cf-jref st "spanLen")))
           (blen (cf-jint (cf-jref st "bufLen")))
           (buf  (make-u8vector blen 0))
           (msg  (make-evolution-raw-slab-message "did:kont:p1" "kv-slab" sid blk buf)))
      (cf-assert-true! "replay-span-ok" (evolution-raw-slab-span-valid? off len blen))
      (cf-assert-true! "replay-msg-ok" (evolution-raw-slab-message? msg))
      (cf-assert-eq! "replay-sid" (evolution-raw-slab-stream-id msg) sid)
      (cf-assert-eq! "replay-blk" (evolution-raw-slab-block-idx msg) blk)
      (cf-assert-eq! "replay-blen" (u8vector-length (evolution-raw-slab-bytes msg)) blen)))

  boundary-check!:
  (lambda ()
    (let* ((buf (u8vector 10 20 30 40))
           (msg (make-evolution-raw-slab-message "did:kont:peer-a" "emmu-kv" 0 0 buf)))
      ;; 1. Valid slab message round-trip
      (cf-assert-true! "msg-valid" (evolution-raw-slab-message? msg))
      (cf-assert-true! "msg-did" (string=? (evolution-raw-slab-peer-did msg) "did:kont:peer-a"))
      (cf-assert-true! "msg-tag" (string=? (evolution-raw-slab-tag msg) "emmu-kv"))
      (cf-assert-eq! "msg-sid" (evolution-raw-slab-stream-id msg) 0)
      (cf-assert-eq! "msg-blk" (evolution-raw-slab-block-idx msg) 0)
      (cf-assert-eq! "msg-bytes" (u8vector-length (evolution-raw-slab-bytes msg)) 4)

      ;; 2. Constructor rejects invalid fields fail-closed
      (cf-assert-true! "mk-rej-empty-did"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "" "tag" 0 0 buf))))
      (cf-assert-true! "mk-rej-nonstr-did"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message 123 "tag" 0 0 buf))))
      (cf-assert-true! "mk-rej-empty-tag"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:a" "" 0 0 buf))))
      (cf-assert-true! "mk-rej-nonstr-tag"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:a" 'tag 0 0 buf))))
      (cf-assert-true! "mk-rej-neg-sid"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:a" "tag" -1 0 buf))))
      (cf-assert-true! "mk-rej-neg-blk"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:a" "tag" 0 -1 buf))))
      (cf-assert-true! "mk-rej-bad-buf"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:a" "tag" 0 0 "bytes"))))

      ;; 3. Predicate rejects forged wire vectors & accessors fail-closed
      (cf-assert-false! "pred-nonvec" (evolution-raw-slab-message? '(kont-raw-slab)))
      (cf-assert-false! "pred-short-vec" (evolution-raw-slab-message? (vector 'kont-raw-slab "a" "b" 0 0)))
      (cf-assert-false! "pred-wrong-tag" (evolution-raw-slab-message? (vector 'other "a" "b" 0 0 buf)))
      (cf-assert-false! "pred-empty-did" (evolution-raw-slab-message? (vector 'kont-raw-slab "" "b" 0 0 buf)))
      (cf-assert-false! "pred-empty-tag" (evolution-raw-slab-message? (vector 'kont-raw-slab "a" "" 0 0 buf)))
      (cf-assert-false! "pred-neg-sid" (evolution-raw-slab-message? (vector 'kont-raw-slab "a" "b" -1 0 buf)))
      (cf-assert-false! "pred-neg-blk" (evolution-raw-slab-message? (vector 'kont-raw-slab "a" "b" 0 -1 buf)))
      (cf-assert-false! "pred-bad-buf" (evolution-raw-slab-message? (vector 'kont-raw-slab "a" "b" 0 0 "nope")))
      (let ((bad (vector 'kont-raw-slab "" "b" -1 0 buf)))
        (cf-assert-true! "acc-did-rej" (cf-rejects-error? (lambda () (evolution-raw-slab-peer-did bad))))
        (cf-assert-true! "acc-tag-rej" (cf-rejects-error? (lambda () (evolution-raw-slab-tag bad))))
        (cf-assert-true! "acc-sid-rej" (cf-rejects-error? (lambda () (evolution-raw-slab-stream-id bad))))
        (cf-assert-true! "acc-blk-rej" (cf-rejects-error? (lambda () (evolution-raw-slab-block-idx bad))))
        (cf-assert-true! "acc-bytes-rej" (cf-rejects-error? (lambda () (evolution-raw-slab-bytes bad)))))

      ;; 4. Overflow-safe span bounds
      (cf-assert-true! "span-zero" (evolution-raw-slab-span-valid? 0 0 0))
      (cf-assert-true! "span-exact" (evolution-raw-slab-span-valid? 16 48 64))
      (cf-assert-true! "span-max-cap"
        (evolution-raw-slab-span-valid? 0 +evolution-max-raw-slab-bytes+ +evolution-max-raw-slab-bytes+))
      (cf-assert-false! "span-over-cap"
        (evolution-raw-slab-span-valid? 0 1 (fx+ +evolution-max-raw-slab-bytes+ 1)))
      (cf-assert-false! "span-neg-off" (evolution-raw-slab-span-valid? -1 4 64))
      (cf-assert-false! "span-neg-len" (evolution-raw-slab-span-valid? 0 -1 64))
      (cf-assert-false! "span-neg-buf" (evolution-raw-slab-span-valid? 0 0 -1))
      (cf-assert-false! "span-off-gt" (evolution-raw-slab-span-valid? 65 0 64))
      (cf-assert-false! "span-len-gt" (evolution-raw-slab-span-valid? 48 17 64))
      (cf-assert-false! "span-nonfx" (evolution-raw-slab-span-valid? "0" 1 64))

      ;; 5. Peer-disconnected reply constructor, predicate & accessor
      (let ((dcr (make-evolution-peer-disconnected-reply "did:kont:peer-b")))
        (cf-assert-true! "dcr-valid" (evolution-peer-disconnected-reply? dcr))
        (cf-assert-true! "dcr-did" (string=? (evolution-peer-disconnected-did dcr) "did:kont:peer-b")))
      (cf-assert-true! "dcr-mk-rej-empty" (cf-rejects-error? (lambda () (make-evolution-peer-disconnected-reply ""))))
      (cf-assert-true! "dcr-mk-rej-nonstr" (cf-rejects-error? (lambda () (make-evolution-peer-disconnected-reply 'peer))))
      (cf-assert-false! "dcr-rej-dotted" (evolution-peer-disconnected-reply? '(__kont_peer_disconnected . closed)))
      (cf-assert-false! "dcr-rej-empty-did" (evolution-peer-disconnected-reply? '(__kont_peer_disconnected "")))
      (cf-assert-false! "dcr-rej-extra" (evolution-peer-disconnected-reply? '(__kont_peer_disconnected "did:a" extra)))
      (cf-assert-false! "dcr-rej-tag" (evolution-peer-disconnected-reply? '(other "did:a")))
      (cf-assert-true! "dcr-did-invalid-empty" (string=? (evolution-peer-disconnected-did '(__kont_peer_disconnected "")) ""))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((buf (make-u8vector 32 (fxmodulo (fx+ tid iter) 256)))
           (msg (make-evolution-raw-slab-message "did:kont:w" "slab" tid iter buf))
           (dcr (make-evolution-peer-disconnected-reply "did:kont:w")))
      (cf-assert-true! "w-msg" (evolution-raw-slab-message? msg))
      (cf-assert-eq! "w-sid" (evolution-raw-slab-stream-id msg) tid)
      (cf-assert-eq! "w-blk" (evolution-raw-slab-block-idx msg) iter)
      (cf-assert-true! "w-span" (evolution-raw-slab-span-valid? 8 24 32))
      (cf-assert-true! "w-dcr" (evolution-peer-disconnected-reply? dcr))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sid  (cf-jint (cf-jref final-st "streamId")))
           (blk  (cf-jint (cf-jref final-st "blockIdx")))
           (off  (cf-jint (cf-jref final-st "spanOff")))
           (len  (cf-jint (cf-jref final-st "spanLen")))
           (blen (cf-jint (cf-jref final-st "bufLen")))
           (forged (vector 'kont-raw-slab "did:kont:p1" "slab" sid blk (make-u8vector 4 0))))
      (cf-assert-false! "attack-forged-slab" (evolution-raw-slab-message? forged))
      (cf-assert-false! "attack-span-oob" (evolution-raw-slab-span-valid? off len blen))
      (cf-assert-true! "attack-mk-rej"
        (cf-rejects-error? (lambda () (make-evolution-raw-slab-message "did:kont:p1" "slab" sid blk (make-u8vector 4 0))))))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionTransportInterfaceSpec. args))
