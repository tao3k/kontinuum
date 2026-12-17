;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/durable-checkpoint-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-decode-fixed)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec)

(include "conformance-funflow-runner.ss")

(def %sample-geom
  '((n-layers . 32) (n-experts . 8) (hidden-dim . 4096)
    (shffn . 2048) (sffn . 1024) (vocab-size . 32000)
    (top-k . 2) (n-hot . 4) (cand-count . 16)))

(def %sample-esc
  '((cand-elide . 2) (cand-jf . 1) (verified-ms? . #t) (delta-ready? . #t)))

(def (%make-rec sid ten epg tot cseq now-ms geom (ql #f) (ae #t))
  (let* ((skh (compute-dsc-session-key-hash sid))
         (rec0 (make-DurableCheckpointRecord
                 sid ten skh epg tot cseq 32 4096 now-ms +dsc-default-ttl-ms+
                 ql ae geom "")))
    (let-values (((ok? shex) (seal-durable-checkpoint-record rec0)))
      (values ok?
              (make-DurableCheckpointRecord
                sid ten skh epg tot cseq 32 4096 now-ms +dsc-default-ttl-ms+
                ql ae geom shex)
              (and ok? (hex-decode-fixed shex 32))))))

(.def (RuntimeEmmuKvDurableCheckpointCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-durable-checkpoint-codec-safety"
  source-path:          "runtime/emmu-kv/durable-checkpoint-codec.ss"
  boundary-probe-id:    "runtime-emmu-kv-durable-checkpoint-codec-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-durable-checkpoint-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Codec sealing, O(1) LUT decodes, JSON key set, safe filename sanitization
    (cf-assert-true!  "codec-sealed" (dsc-codec-sealed?))
    (cf-assert-true!  "caps-ok"      (emmu-has-durable-streaming-checkpoint?))
    (cf-assert-eq!    "caps-val"     (durable-streaming-checkpoint-caps) +dsc-cap-all+)
    (cf-assert-true!  "key-known1"   (dsc-json-key-known? "format"))
    (cf-assert-true!  "key-known2"   (dsc-json-key-known? "seal_sha256"))
    (cf-assert-false! "key-unk"      (dsc-json-key-known? "bogus_key"))
    (cf-assert-false! "key-nonstr"   (dsc-json-key-known? 'format))

    (cf-assert-eq! "slot-0"   (dsc-decode-slot-status 0) 'valid)
    (cf-assert-eq! "slot-3"   (dsc-decode-slot-status 3) 'tampered)
    (cf-assert-eq! "slot-7"   (dsc-decode-slot-status 7) 'expired)
    (cf-assert-eq! "slot-oob" (dsc-decode-slot-status 99) 'corrupt)
    (cf-assert-eq! "slot-neg" (dsc-decode-slot-status -1) 'corrupt)
    (cf-assert-eq! "orig-1"   (dsc-decode-origin 1) 'primary)
    (cf-assert-eq! "orig-2"   (dsc-decode-origin 2) 'previous)
    (cf-assert-eq! "orig-oob" (dsc-decode-origin 9) 'none)
    (cf-assert-eq! "rec-0"    (dsc-decode-recovery-status 0) 'ok)
    (cf-assert-eq! "rec-5"    (dsc-decode-recovery-status 5) 'cursor-conflict)
    (cf-assert-eq! "rec-oob"  (dsc-decode-recovery-status 9) 'both-rejected)
    (cf-assert-eq! "rot-0"    (dsc-decode-rotation-action 0) 'skip-absent)
    (cf-assert-eq! "rot-1"    (dsc-decode-rotation-action 1) 'promote)
    (cf-assert-eq! "rot-2"    (dsc-decode-rotation-action 2) 'skip-poisoned)
    (cf-assert-eq! "rot-oob"  (dsc-decode-rotation-action 9) 'reject-regress)

    (cf-assert-true! "fn-clean"   (equal? (dsc-safe-filename-key "sess-01_AZ") "sess-01_AZ"))
    (cf-assert-true! "fn-sanit"   (equal? (dsc-safe-filename-key "../a/b:c") "___a_b_c"))
    (cf-assert-true! "fn-rej-bad" (cf-rejects-error? (lambda () (dsc-safe-filename-key 'bad))))

    ;; 2. Deterministic single-buffer geometry digest & session key hash
    (let* ((g1 (compute-dsc-geometry-digest 32 8 4096 2048 1024 32000 2))
           (g2 (compute-dsc-geometry-digest 32 8 4096 2048 1024 32000 2))
           (g3 (compute-dsc-geometry-digest 33 8 4096 2048 1024 32000 2))
           (sk1 (compute-dsc-session-key-hash "sess-alpha"))
           (sk2 (compute-dsc-session-key-hash "sess-alpha"))
           (sk-empty (compute-dsc-session-key-hash "")))
      (cf-assert-true! "geom-pos"  (> g1 0))
      (cf-assert-eq!   "geom-det"  g1 g2)
      (cf-assert-true! "geom-diff" (not (= g1 g3)))
      (cf-assert-true! "sk-pos"    (> sk1 0))
      (cf-assert-eq!   "sk-det"    sk1 sk2)
      (cf-assert-eq!   "sk-empty"  sk-empty 0)

      ;; 3. Structural validation, sealing, JSON round-trip & canonical u64 parsing
      (let-values (((ok1 r1 s1) (%make-rec "sess-alpha" 7 1 256 64 1000 g1))
                   ((ok2 r2 s2) (%make-rec "sess-alpha" 7 2 256 128 2000 g1)))
        (cf-assert-true! "seal1-ok" ok1)
        (cf-assert-true! "seal2-ok" ok2)
        (cf-assert-true! "struct-ok" (dsc-validate-structural? r1))
        (cf-assert-true! "ct-eq"     (dsc-ct-eq-u8? s1 s1))
        (cf-assert-false! "ct-neq"   (dsc-ct-eq-u8? s1 s2))

        ;; Hardened structural rejections: empty sid, negative slot-bytes, bad booleans, cseq > tot
        (cf-assert-false! "bad-sid"
          (dsc-validate-structural?
            (make-DurableCheckpointRecord "" 7 sk1 1 256 64 32 4096 1000 300000 #f #t g1 "")))
        (cf-assert-false! "bad-cseq"
          (dsc-validate-structural?
            (make-DurableCheckpointRecord "s" 7 sk1 1 256 300 32 4096 1000 300000 #f #t g1 "")))
        (cf-assert-false! "bad-sby"
          (dsc-validate-structural?
            (make-DurableCheckpointRecord "s" 7 sk1 1 256 64 32 -1 1000 300000 #f #t g1 "")))
        (cf-assert-false! "bad-ql"
          (dsc-validate-structural?
            (make-DurableCheckpointRecord "s" 7 sk1 1 256 64 32 4096 1000 300000 1 #t g1 "")))

        ;; JSON encode/decode round-trip + canonical decimal u64 guard
        (let ((raw (dsc-record->json-string r1 %sample-geom %sample-esc)))
          (let-values (((pok? params su8 prec _pgeom _pesc) (dsc-parse-checkpoint-json raw)))
            (cf-assert-true! "json-rt-ok" pok?)
            (cf-assert-eq!   "json-rt-len" (u64vector-length params) 12)
            (cf-assert-true! "json-rt-seal" (dsc-ct-eq-u8? su8 s1))
            (cf-assert-eq!   "json-rt-epg" (DurableCheckpointRecord-epoch-gen prec) 1))
          ;; Reject malformed JSON, empty string, and non-decimal Scheme reader syntax `#x10`
          (let-values (((pok-empty _p _s _r _g _e) (dsc-parse-checkpoint-json "")))
            (cf-assert-false! "json-empty-rej" pok-empty))
          (let-values (((pok-bad _p _s _r _g _e) (dsc-parse-checkpoint-json "{not-json")))
            (cf-assert-false! "json-bad-rej" pok-bad))
          (let-values (((pok-hex _p _s _r _g _e)
                        (dsc-parse-checkpoint-json
                          (string-append "{\"format\":\"kontinuum-durable-stream-checkpoint\","
                                         "\"session_id\":\"s\",\"tenant_domain\":7,"
                                         "\"session_key_hash\":\"#x10\"}"))))
            (cf-assert-false! "json-hex-rej" pok-hex)))

        ;; 4. Poison-proof rotation guard & dual-slot A/B recovery arbitration
        (let-values (((allow1 rot1 act1 st1) (dsc-check-rotation-pure #f #f #f #f r1)))
          (cf-assert-true!  "rot-abs-allow" allow1)
          (cf-assert-false! "rot-abs-rot"   rot1)
          (cf-assert-eq!    "rot-abs-act"   act1 'skip-absent)
          (cf-assert-eq!    "rot-abs-st"    st1 200))
        (let-values (((allow2 rot2 act2 st2) (dsc-check-rotation-pure #t #t r1 s1 r2)))
          (cf-assert-true! "rot-pro-allow" allow2)
          (cf-assert-true! "rot-pro-rot"   rot2)
          (cf-assert-eq!   "rot-pro-act"   act2 'promote)
          (cf-assert-eq!   "rot-pro-st"    st2 200))
        ;; Epoch regression rejected fail-closed with 409
        (let-values (((allow3 rot3 act3 st3) (dsc-check-rotation-pure #t #t r2 s2 r1)))
          (cf-assert-false! "rot-reg-allow" allow3)
          (cf-assert-false! "rot-reg-rot"   rot3)
          (cf-assert-eq!    "rot-reg-act"   act3 'reject-regress)
          (cf-assert-eq!    "rot-reg-st"    st3 409))
        ;; Poisoned primary skipped without overwriting previous
        (let-values (((allow4 rot4 act4 st4) (dsc-check-rotation-pure #t #t r1 s2 r2)))
          (cf-assert-true!  "rot-poi-allow" allow4)
          (cf-assert-false! "rot-poi-rot"   rot4)
          (cf-assert-eq!    "rot-poi-act"   act4 'skip-poisoned)
          (cf-assert-eq!    "rot-poi-st"    st4 200))

        ;; Recovery arbitration: picks higher epoch B (previous) and self-heals primary
        (let ((plan (dsc-verify-and-plan-recovery-pure
                      #t #t r1 s1 #t #t r2 s2 7 sk1 g1 2500 128 #f)))
          (cf-assert-true! "arb-admit" (cdr (assq 'admitted? plan)))
          (cf-assert-eq!   "arb-orig"  (cdr (assq 'origin plan)) 'previous)
          (cf-assert-true! "arb-heal"  (cdr (assq 'self-heal-primary? plan)))
          (cf-assert-eq!   "arb-epg"   (cdr (assq 'recovered-epoch-gen plan)) 2)
          (cf-assert-eq!   "arb-nxt"   (cdr (assq 'next-epoch-gen plan)) 3)
          (cf-assert-eq!   "arb-es"    (cdr (assq 'emit-start plan)) 128)
          (cf-assert-eq!   "arb-ee"    (cdr (assq 'emit-end plan)) 160))
        ;; Invalid negative/non-exact now-ms fails closed as expired
        (let ((plan-bad-now (dsc-verify-and-plan-recovery-pure
                              #t #t r1 s1 #f #f #f #f 7 sk1 g1 -5 64 #f)))
          (cf-assert-false! "arb-bad-now-admit" (cdr (assq 'admitted? plan-bad-now)))
          (cf-assert-eq!    "arb-bad-now-st"    (cdr (assq 'recovery-status plan-bad-now)) 'expired))
        ;; Zero tenant fails closed 403
        (let ((plan-t0 (dsc-verify-and-plan-recovery-pure
                         #t #t r1 s1 #f #f #f #f 0 sk1 g1 2500 64 #f)))
          (cf-assert-false! "arb-t0-admit" (cdr (assq 'admitted? plan-t0)))
          (cf-assert-eq!    "arb-t0-http"  (cdr (assq 'http-status plan-t0)) 403)))))

  state-check!:
  (lambda (st _idx)
    (let* ((ten  (cf-jint (cf-jref st "tenantDomain")))
           (epg  (cf-jint (cf-jref st "epochGen")))
           (cseq (cf-jint (cf-jref st "committedSeq")))
           (tot  (cf-jint (cf-jref st "totalTokens")))
           (sc   (cf-jint (cf-jref st "slotCode")))
           (cs   (cf-jbool (cf-jref st "codecSealed")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (g    (compute-dsc-geometry-digest 32 8 4096 2048 1024 32000 2)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and cs (dsc-codec-sealed?)))
      (let-values (((ok? rec _su8) (%make-rec "trace-sess" ten epg tot cseq 1000 g)))
        (cf-assert-true! "st-seal-ok" ok?)
        (cf-assert-true! "st-struct"  (dsc-validate-structural? rec))
        (cf-assert-true! "st-slot-sym" (symbol? (dsc-decode-slot-status sc))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((g   (compute-dsc-geometry-digest 32 8 4096 2048 1024 32000 2))
           (sid (string-append "w-" (number->string wid) "-" (number->string it))))
      (let-values (((ok? rec su8) (%make-rec sid 7 (fx+ 1 it) 256 64 1000 g)))
        (cf-assert-true! "w-sealed" (dsc-codec-sealed?))
        (cf-assert-true! "w-ok"     ok?)
        (cf-assert-true! "w-ct"     (dsc-ct-eq-u8? su8 su8))
        (cf-assert-true! "w-valid"  (dsc-validate-structural? rec)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((ten  (cf-jint (cf-jref final-st "tenantDomain")))
           (epg  (cf-jint (cf-jref final-st "epochGen")))
           (cseq (cf-jint (cf-jref final-st "committedSeq")))
           (tot  (cf-jint (cf-jref final-st "totalTokens")))
           (sc   (cf-jint (cf-jref final-st "slotCode")))
           (g    (compute-dsc-geometry-digest 32 8 4096 2048 1024 32000 2))
           (bad  (make-DurableCheckpointRecord "atk" ten 1 epg tot cseq 32 4096 1000 300000 #f #t g "")))
      (cf-assert-false! "atk-struct-rej" (dsc-validate-structural? bad))
      (cf-assert-eq!    "atk-slot-oob"   (dsc-decode-slot-status sc) 'corrupt)
      (let-values (((ok? _shex) (seal-durable-checkpoint-record bad)))
        (cf-assert-false! "atk-seal-rej" ok?)))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvDurableCheckpointCodecSafetySpec. args))
