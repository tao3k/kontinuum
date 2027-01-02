;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/json_proto_codec_contract_safety_spec.qnt` to
;;; REAL `profiles/inference/json-proto-codec.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .ref .slot?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def RegimeEnum (ProtoSymbolEnum '(fast balanced audit)))
(def BaseContract
  (ProtoRecord
    (list (list 'workers ProtoInteger 4)
          (list 'regime RegimeEnum 'fast)
          (list 'temperature ProtoReal 0.7))))

(def (milli->json-str tm)
  (if (fx< tm 0)
    (string-append "-" (milli->json-str (fx- 0 tm)))
    (let* ((wh (fxquotient tm 1000))
           (fr (fxmodulo tm 1000))
           (fs (number->string fr))
           (pad (cond ((fx< fr 10) "00") ((fx< fr 100) "0") (else ""))))
      (string-append (number->string wh) "." pad fs))))

(def (code->regime c)
  (case c ((1) "fast") ((2) "balanced") ((3) "audit") (else "illegal")))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (let ((base (record-defaults BaseContract)))
          (for-each
            (lambda (st)
              (let* ((w (itf-int (jref st "workers")))
                     (rc (itf-int (jref st "regimeCode")))
                     (tm (itf-int (jref st "temperatureMilli")))
                     (q-viol (itf-int (jref st "invalidDecodeViolations")))
                     (txt (string-append "{\"workers\":" (number->string w)
                                         ",\"regime\":\"" (code->regime rc) "\""
                                         ",\"temperature\":" (milli->json-str tm) "}"))
                     (decoded (json-proto-decode BaseContract txt base: base)))
                (assert-eq! 'itf-zero-viol 0 q-viol)
                (assert-eq! 'itf-workers (.ref decoded 'workers) w)
                (assert-eq! 'itf-regime (.ref decoded 'regime) (string->symbol (code->regime rc)))
                (assert-true! 'itf-temp-finite (finite? (.ref decoded 'temperature)))))
            states))))))

(def (run-boundary-probes!)
  ;; 1. All scalar types, enums, symbol enums, nested records, lists
  (let* ((NestedContract
           (ProtoRecord
             (list (list 'label ProtoNonEmptyString "default")
                   (list 'tag ProtoSymbol 'core)
                   (list 'enabled ProtoBool #t))))
         (FullContract
           (record-extend BaseContract
             (ProtoRecord
               (list (list 'mode (ProtoEnum '("strict" "relaxed")) "strict")
                     (list 'notes ProtoString "")
                     (list 'items (ProtoList ProtoInteger) '())
                     (list 'nested NestedContract (record-defaults NestedContract))
                     (list 'children (ProtoList NestedContract) '())))))
         (base (record-defaults FullContract))
         (ovr (json-proto-text FullContract
                "{\"workers\":12,\"regime\":\"audit\",\"mode\":\"relaxed\",\"items\":[1,2,3],\"nested\":{\"label\":\"hi\",\"tag\":\"custom\",\"enabled\":false},\"children\":[{\"label\":\"c1\"}]}"))
         (comp (proto-compose ovr base))
         (jhash (proto->json-hash FullContract comp)))
    ;; Absent slots inherit from base via proto-compose
    (assert-eq! 'comp-workers (.ref comp 'workers) 12)
    (assert-eq! 'comp-regime (.ref comp 'regime) 'audit)
    (assert-eq! 'comp-temp (.ref comp 'temperature) 0.7)
    (assert-eq! 'comp-nested-label (.ref (.ref comp 'nested) 'label) "hi")
    (assert-eq! 'comp-nested-tag (.ref (.ref comp 'nested) 'tag) 'custom)
    (assert-eq! 'comp-nested-en (.ref (.ref comp 'nested) 'enabled) #f)
    (assert-true! 'rej-empty-symbol (throws? (lambda () (json-proto-text NestedContract "{\"tag\":\"\"}"))))
    (assert-eq! 'comp-items (.ref comp 'items) '(1 2 3))
    (assert-eq! 'comp-children-len (length (.ref comp 'children)) 1)
    (assert-eq! 'comp-child0-tag (.ref (car (.ref comp 'children)) 'tag) 'core)
    ;; Roundtrip hash serialization
    (assert-eq! 'rt-workers (hash-ref jhash "workers") 12)
    (assert-eq! 'rt-regime (hash-ref jhash "regime") "audit")
    (assert-eq! 'rt-nested-label (hash-ref (hash-ref jhash "nested") "label") "hi")
    (assert-eq! 'rt-items (hash-ref jhash "items") '(1 2 3))
    ;; Empty text decode preserves defaults
    (let ((d-empty (json-proto-decode FullContract "" base: base)))
      (assert-eq! 'empty-text-workers (.ref d-empty 'workers) 4)))
  ;; 2. Strict fail-closed rejections: non-finite real, inexact integer, empty string, unknown slot, non-string key, invalid list elem, non-record extend
  (assert-eq! 'elem-real-inf (element? ProtoReal +inf.0) #f)
  (assert-eq! 'elem-real-nan (element? ProtoReal +nan.0) #f)
  (assert-eq! 'elem-int-inexact (element? ProtoInteger 1.0) #f)
  (assert-eq! 'elem-nes-empty (element? ProtoNonEmptyString "") #f)
  (assert-eq! 'elem-bogus-list (element? (ProtoList 42) '(1 2)) #f)
  (assert-true! 'rej-unknown-slot (throws? (lambda () (json-proto-text BaseContract "{\"bogus\":1}"))))
  (assert-true! 'rej-bad-json (throws? (lambda () (json-proto-text BaseContract "{broken"))))
  (assert-true! 'rej-bad-enum (throws? (lambda () (json-proto-text BaseContract "{\"regime\":\"invalid\"}"))))
  (assert-true! 'rej-bad-int (throws? (lambda () (json-proto-text BaseContract "{\"workers\":1.5}"))))
  (assert-true! 'rej-bad-decode-type (throws? (lambda () (json-proto-decode BaseContract 12345))))
  (assert-true! 'rej-bad-extend (throws? (lambda () (record-extend BaseContract 'not-a-record))))
  (let ((bad-ht (make-hash-table)))
    (hash-put! bad-ht 99 1)
    (assert-true! 'rej-nonstring-key (throws? (lambda () (json-proto-datum BaseContract bad-ht)))))
  (let ((bad-real-ht (make-hash-table)))
    (hash-put! bad-real-ht "temperature" +inf.0)
    (assert-true! 'rej-inf-real-datum (throws? (lambda () (json-proto-datum BaseContract bad-real-ht)))))
  ;; 3. Scanner & fault counter API
  (let ((box (make-atomic-box '())))
    (scan-json-proto! '(begin (def x (json-proto BaseContract "cfg.json"))) "/tmp" box)
    (assert-eq! 'scan-count (length (atomic-box-ref box)) 1))
  (reset-json-proto-codec-fault-count!)
  (assert-eq! 'fault-reset (json-proto-codec-fault-count) 0)
  (displayln "[REFUTE-PROBE] kind=boundary id=json-proto-codec-contract-safety:scalars-enums-lists-extend-and-compose"))

(def (run-concurrency-probes!)
  (let* ((base (record-defaults BaseContract))
         (threads
           (map (lambda (tid)
                  (spawn
                    (lambda ()
                      (let lp ((i 0))
                        (when (fx< i 60)
                          (let* ((w (fx+ 1 (fxmodulo (fx+ i tid) 16)))
                                 (txt (string-append "{\"workers\":" (number->string w) ",\"regime\":\"balanced\"}"))
                                 (d (json-proto-decode BaseContract txt base: base)))
                            (assert-eq! 'conc-w (.ref d 'workers) w)
                            (assert-eq! 'conc-r (.ref d 'regime) 'balanced)
                            (assert-true! 'conc-rej (throws? (lambda () (json-proto-text BaseContract "{\"nope\":1}")))))
                          (lp (fx+ i 1)))))))
                '(0 1 2 3 4 5 6 7))))
    (for-each thread-join! threads))
  (displayln "[REFUTE-PROBE] kind=concurrency id=json-proto-codec-contract-safety:concurrent-8thread-decode-and-fault-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps")))
        (base (record-defaults BaseContract)))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (w (itf-int (jref st "workers")))
               (rc (itf-int (jref st "regimeCode")))
               (tm (itf-int (jref st "temperatureMilli")))
               (txt (string-append "{\"workers\":" (number->string w)
                                   ",\"regime\":\"" (code->regime rc) "\""
                                   ",\"temperature\":" (milli->json-str tm) "}")))
          (when (throws? (lambda () (json-proto-decode BaseContract txt base: base)))
            (emit-refute-probe! "backward-refute" "json-proto-codec-contract-safety:attack:unknown-slot-or-untyped-list-bypass")
            (displayln "CONFORMANCE-ATTACK-REJECTED regimeCode=" rc)
            (exit 1))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi json-proto-codec-contract-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
