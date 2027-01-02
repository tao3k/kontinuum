;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 12:
;;;   - Lever H19: Algebraic Speculative Memo-Trees (bounded flat C11 O(1)
;;;     4-gram anchor table, W <= 63 cap, fresher trace preference, exact
;;;     4-token collision guard, `(model-digest, quant-mode)` domain isolation,
;;;     `C1` MoE DRAM thrash clamp vs clustered routing, bi-temporal zone &
;;;     `fact_kt` retraction + late-record refusal, exact `0-ULP` greedy
;;;     verification parity with `0.0000%` output decay, 8-thread Actor-Fanout
;;;     concurrent read/write safety, Bit-30 opcode-15 `DRAFT_GRAFT` `48..284 B`
;;;     codec roundtrip, and live 2-node mTLS `remote-spec-memo-graft!`).
;;;   - Lever H20a: Dual-Custody Attention-Sink Delta KV Paging (exact page
;;;     conservation, exact FP16 sinks + sliding tail, mandatory `middle-quant
;;;     == 0` under `Audit0ULP`, `3.64x`/`3.95x` compression under
;;;     `FastCommodity` (`sink=4, tail=64`), and short-context edge cases `total = 0, 2, 20`).
;;;
;;; Grounded in `ActorSpecMemoTreeAndSinkPagingSafety.lean` (10/10, 0 sorryAx)
;;; and CBMC `spec-memo-and-sink-paging-c11/harness.c` (`0/35`, `8/8` mutants).

(import :std/test
        :std/actor
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/spec-memo-tree)

(export actor-spec-memo-and-sink-paging-test)

(def %pass (string->utf8 "kont-r12-smt-test-pass"))

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values did (open-ensemble-actor-host did cap))))

(def actor-spec-memo-and-sink-paging-test
  (test-suite "H19 Algebraic Speculative Memo-Tree & H20a Sink KV Paging"

    (test-case "H19 C11 memo-tree graft, W<=63 cap, freshness, isolation, C1 MoE clamp & retraction"
      (let ((idx (open-spec-memo-index! cap-traces: 16 max-trace-len: 160))
            (md-qwen  #x35b0a3b000000001)
            (md-gemma #x31b0000000000002))
        (dynamic-wind void
          (lambda ()
            ;; Too-short trace (`<= 4` tokens) is rejected cleanly
            (check (spec-memo-record! idx md-qwen 4 1 100 (u32vector 1 2 3 4)) => #f)
            ;; Record 128-token verified Qwen4 trace in zone 1 (bit 0), kt=100
            (let ((tr1 (%make-seq 1000 128))
                  (tail (u32vector 1010 1011 1012 1013)))
              (check (spec-memo-record! idx md-qwen 4 1 100 tr1) => #t)
              ;; Requesting W=120 MUST clamp strictly to W=63!
              (let-values (((got ov) (spec-memo-graft! idx md-qwen 4 tail 120)))
                (check got => 63)
                (check (u32vector-ref ov 0) => 1014)
                (check (u32vector-ref ov 62) => 1076))
              ;; Single-token near-miss anchor must NOT match
              (let-values (((got-nm _ov) (spec-memo-graft! idx md-qwen 4
                                                           (u32vector 1010 1011 1012 9999) 63)))
                (check got-nm => 0))
              ;; Model & quant_mode domain isolation (Qwen4 != Gemma-4-31B; q4 != q8)
              (let-values (((g-m _o1) (spec-memo-graft! idx md-gemma 4 tail 63))
                           ((g-q _o2) (spec-memo-graft! idx md-qwen  8 tail 63)))
                (check g-m => 0)
                (check g-q => 0))
              ;; Fresher trace sharing the same 4-gram anchor wins immediately
              (let ((tr-fresh (make-u32vector 32)))
                (u32vector-set! tr-fresh 0 1010)
                (u32vector-set! tr-fresh 1 1011)
                (u32vector-set! tr-fresh 2 1012)
                (u32vector-set! tr-fresh 3 1013)
                (do ((i 4 (fx+ i 1))) ((fx= i 32))
                  (u32vector-set! tr-fresh i (fx+ 5000 i)))
                (check (spec-memo-record! idx md-qwen 4 1 105 tr-fresh) => #t)
                (let-values (((got-f ov-f) (spec-memo-graft! idx md-qwen 4 tail 63)))
                  (check got-f => 28)
                  (check (u32vector-ref ov-f 0) => 5004)
                  (check (u32vector-ref ov-f 27) => 5031)))
              ;; C1 MoE DRAM thrash clamp:
              ;;   thrashing: bS=1200, bE=65, uniq=221 -> draft=15565 >= serial=8*(1200+520)=13760 => W <= 4!
              ;;   clustered: bS=1200, bE=65, uniq=16, k=8, acc=4 -> draft=2240 < serial=6880 => full W!
              (let ((tr-big (%make-seq 2000 128))
                    (t-big  (u32vector 2000 2001 2002 2003)))
                (check (spec-memo-record! idx md-qwen 4 2 110 tr-big) => #t)
                (let-values (((w-thr _o1) (spec-memo-graft-adaptive!
                                            idx md-qwen 4 t-big req-w: 63 is-moe?: #t
                                            b-shared: 1200 b-expert: 65 uniq-exp: 221
                                            k-exp: 8 exp-accept: 8))
                             ((w-clu _o2) (spec-memo-graft-adaptive!
                                            idx md-qwen 4 t-big req-w: 63 is-moe?: #t
                                            b-shared: 1200 b-expert: 65 uniq-exp: 16
                                            k-exp: 8 exp-accept: 4))
                             ((w-den _o3) (spec-memo-graft-adaptive!
                                            idx md-qwen 4 t-big req-w: 99 is-moe?: #f)))
                  (check w-thr => 4)
                  (check w-clu => 63)
                  (check w-den => 63)))
              ;; Record stale-kt trace (zone 4, kt=250) and immune sibling (zone 8, kt=90)
              (let ((tr-stale  (%make-seq 3000 32))
                    (tr-immune (%make-seq 4000 32)))
                (check (spec-memo-record! idx md-gemma 4 4 250 tr-stale) => #t)
                (check (spec-memo-record! idx md-gemma 4 8 90  tr-immune) => #t)
                ;; Retract zone bit 0 (= 1) and cap max-valid-kt = 200:
                ;; drops tr1, tr-fresh (zone 1) + tr-stale (kt=250 > 200) = 3 traces!
                (check (spec-memo-retract! idx 1 200) => 3)
                ;; Retracted zone 1 and stale kt=250 refuse grafts & refuse late inserts
                (let-values (((g1 _o1) (spec-memo-graft! idx md-qwen 4 tail 63))
                             ((g2 _o2) (spec-memo-graft! idx md-gemma 4 (u32vector 3000 3001 3002 3003) 63))
                             ((g3 o3)  (spec-memo-graft! idx md-gemma 4 (u32vector 4000 4001 4002 4003) 63)))
                  (check g1 => 0)
                  (check g2 => 0)
                  (check g3 => 28)
                  (check (u32vector-ref o3 0) => 4004))
                (check (spec-memo-record! idx md-qwen 4 1 50 (%make-seq 9000 16)) => #f)
                (check (spec-memo-record! idx md-gemma 4 8 201 (%make-seq 9100 16)) => #f)
                ;; Stats counters reflect exact live & retracted counts (tr-big + tr-immune = 2 live)
                (let ((st (spec-memo-stats idx)))
                  (check (%al st 'live-traces) => 2)
                  (check (%al st 'recorded-total) => 5)
                  (check (%al st 'retracted-traces) => 3)
                  (check (> (%al st 'hits) 0) => #t)
                  (check (> (%al st 'tokens-grafted) 0) => #t)))))
          (lambda () (close-spec-memo-index! idx)))))

    (test-case "H19 exact 0-ULP greedy verification parity (0.0000% output decay)"
      (let* ((w 63)
             (draft (%make-seq 700 63))
             ;; Case A: full accept (all 63 match, bonus token 9999 at index 63 -> emits 64)
             (tgt-full (let ((v (%make-seq 700 64)))
                         (u32vector-set! v 63 9999) v))
             ;; Case B: first mismatch at index 17 -> accepts 17, emits 18 ending in oracle 8888
             (tgt-mid  (let ((v (%make-seq 700 64)))
                         (u32vector-set! v 17 8888)
                         (u32vector-set! v 18 7777) v))
             ;; Case C: mismatch at index 0 -> accepts 0, emits 1 oracle token 6666
             (tgt-zero (let ((v (%make-seq 700 64)))
                         (u32vector-set! v 0 6666) v)))
        (let-values (((a-f e-f) (spec-memo-verify-step draft w tgt-full))
                     ((a-m e-m) (spec-memo-verify-step draft w tgt-mid))
                     ((a-z e-z) (spec-memo-verify-step draft w tgt-zero)))
          (check a-f => 63)
          (check (u32vector-length e-f) => 64)
          (check (equal? e-f tgt-full) => #t)
          (check a-m => 17)
          (check (u32vector-length e-m) => 18)
          (do ((i 0 (fx+ i 1))) ((fx= i 18))
            (check (u32vector-ref e-m i) => (u32vector-ref tgt-mid i)))
          (check a-z => 0)
          (check (u32vector-length e-z) => 1)
          (check (u32vector-ref e-z 0) => 6666))))

    (test-case "H19 Bit-30 opcode-15 (48..284B) codec, 8-thread RW stress & live 2-node mTLS"
      ;; Codec roundtrip: 48B REQ (4 tokens) and 284B max REPLY (63 tokens)
      (let* ((req-t (u32vector 11 22 33 44))
             (req-f (cdr (encode-fast-rpc-draft-graft "dg" #xdeadbeef00112233 #x0f 420
                                                      4 0 63 req-t 4 7 +frpc-flag-req+)))
             (req-bl (fxand (decode-u32-be req-f 0) #x3fffffff))
             (rep-t (%make-seq 500 63))
             (rep-f (cdr (encode-fast-rpc-draft-graft "" #xdeadbeef00112233 #x0f 420
                                                      4 +smt-st-hit+ 63 rep-t 63 7 +frpc-flag-reply+)))
             (rep-bl (fxand (decode-u32-be rep-f 0) #x3fffffff)))
        (check req-bl => (fx+ 10 2 48))
        (check rep-bl => (fx+ 10 0 284))
        (let-values (((an msg) (decode-fast-rpc-body "did:p" req-f req-bl 4)))
          (check an => "dg")
          (check (fast-rpc-opcode msg) => +frpc-op-draft-graft+)
          (let ((pl (fast-rpc-payload msg)))
            (check (dg-frame-model-digest pl) => #xdeadbeef00112233)
            (check (dg-frame-zone-mask pl) => #x0f)
            (check (dg-frame-fact-kt pl) => 420)
            (check (dg-frame-quant-mode pl) => 4)
            (check (dg-frame-max-w pl) => 63)
            (check (equal? (dg-frame-toks pl) req-t) => #t)))
        (let-values (((_an2 msg2) (decode-fast-rpc-body "did:p" rep-f rep-bl 4)))
          (let ((pl2 (fast-rpc-payload msg2)))
            (check (dg-frame-status pl2) => +smt-st-hit+)
            (check (equal? (dg-frame-toks pl2) rep-t) => #t))))

      ;; 8-thread concurrent Actor-Fanout read + write stress (6 readers + 2 writers)
      (let ((idx (open-spec-memo-index! cap-traces: 64 max-trace-len: 128))
            (md #xfeedface12345678)
            (go-b (make-atomic-fxbox 0))
            (errs (make-atomic-fxbox 0)))
        (dynamic-wind void
          (lambda ()
            (spec-memo-record! idx md 4 1 10 (%make-seq 100 96))
            (let ((ths (let lp ((k 0) (acc '()))
                         (if (fx= k 8) acc
                             (lp (fx+ k 1)
                                 (cons (spawn/name (list 'smt-rw k)
                                         (lambda ()
                                           (let sp ()
                                             (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                               (thread-yield!) (sp)))
                                           (if (fx< k 6)
                                             (let ((tl (u32vector 104 105 106 107))
                                                   (ov (make-u32vector 63 0)))
                                               (do ((i 0 (fx+ i 1))) ((fx= i 2000))
                                                 (let-values (((g _o) (spec-memo-graft! idx md 4 tl 63 ov)))
                                                   (when (and (fx> g 0) (not (fx= (u32vector-ref ov 0) 108)))
                                                     (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed))))))
                                             (do ((i 0 (fx+ i 1))) ((fx= i 60))
                                               (spec-memo-record! idx md 4 2 (fx+ 20 i)
                                                                  (%make-seq (fx+ 10000 (fx* k 5000) (fx* i 40)) 40))))))
                                       acc))))))
              (atomic-fxbox-set! go-b 1 (memory-order release))
              (for-each thread-join! ths)
              (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)))
          (lambda () (close-spec-memo-index! idx))))

      ;; Live 2-node mTLS 1-RTT DRAFT_GRAFT: hit -> wrong-model miss -> retract -> miss
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (idx (open-spec-memo-index! cap-traces: 32 max-trace-len: 160))
             (md #x26b0a4b000000003)
             (tail (u32vector 8010 8011 8012 8013))
             (act #f))
        (spec-memo-record! idx md 4 4 300 (%make-seq 8000 128))
        (let-values (((_cd chost) (%make-node-host rcap rdid expire))
                     ((sd shost) (%make-node-host rcap rdid expire)))
          (dynamic-wind void
            (lambda ()
              (let ((saddr (ensemble-host-listen! shost (InetAddress localhost4 0))))
                (set! act (spawn-spec-memo-actor! shost idx actor-name: "smt/t"))
                (ensemble-host-connect! chost sd (list saddr))
                ;; Full 63-token remote hit in 1 RTT
                (let-values (((hit? tv) (remote-spec-memo-graft! chost sd md 4 tail actor-name: "smt/t")))
                  (check hit? => #t)
                  (check (u32vector-length tv) => 63)
                  (check (u32vector-ref tv 0) => 8014)
                  (check (u32vector-ref tv 62) => 8076))
                ;; Wrong model digest -> strict miss
                (let-values (((hit2? tv2) (remote-spec-memo-graft! chost sd #x999 4 tail actor-name: "smt/t")))
                  (check hit2? => #f)
                  (check (u32vector-length tv2) => 0))
                ;; Retract zone bit 2 (= 4) -> immediate remote miss!
                (check (spec-memo-retract! idx 4) => 1)
                (let-values (((hit3? tv3) (remote-spec-memo-graft! chost sd md 4 tail actor-name: "smt/t")))
                  (check hit3? => #f)
                  (check (u32vector-length tv3) => 0))))
            (lambda ()
              (when act (stop-spec-memo-actor! act))
              (with-catch void (lambda () (ensemble-host-close! chost)))
              (with-catch void (lambda () (ensemble-host-close! shost)))
              (close-spec-memo-index! idx))))))

    (test-case "H20a dual-custody attention-sink KV paging: Audit0ULP, FastCommodity & edges"
      ;; 128K context analog (2048 pages, sink=4, tail=64, FP16=16KiB, Q4=4KiB)
      (let ((r-aud (kv-sink-paging-report 2048 sink-pages: 4 tail-pages: 64 audit-0ulp?: #t))
            (r-fst (kv-sink-paging-report 2048 sink-pages: 4 tail-pages: 64 audit-0ulp?: #f))
            (r-1m  (kv-sink-paging-report 16384 sink-pages: 4 tail-pages: 64 audit-0ulp?: #f)))
        (check (%al r-aud 'sink-pages) => 4)
        (check (%al r-aud 'middle-fp16) => 1980)
        (check (%al r-aud 'middle-quant) => 0)
        (check (%al r-aud 'tail-pages) => 64)
        (check (= (%al r-aud 'compression-x) 1.0) => #t)
        (check (%al r-fst 'sink-pages) => 4)
        (check (%al r-fst 'middle-fp16) => 0)
        (check (%al r-fst 'middle-quant) => 1980)
        (check (%al r-fst 'tail-pages) => 64)
        (check (+ (%al r-fst 'sink-pages) (%al r-fst 'middle-fp16)
                  (%al r-fst 'middle-quant) (%al r-fst 'tail-pages)) => 2048)
        ;; 2048*4 / (68*4 + 1980) = 8192 / 2252 = 3.63765... wait: check exact ratio!
        (check (> (%al r-fst 'compression-x) 3.63) => #t)
        (check (< (%al r-fst 'compression-x) 3.65) => #t)
        ;; 1M context (16384 pages): 65536 / (272 + 16316) = 3.9508...
        (check (> (%al r-1m 'compression-x) 3.95) => #t))
      ;; Short-context edge cases: total = 0, total = 2 (< sink), total = 20 (< sink + tail)
      (let-values (((s0 mf0 mq0 t0) (kv-plan-sink-paging 0 4 64 #f))
                   ((s2 mf2 mq2 t2) (kv-plan-sink-paging 2 4 64 #f))
                   ((s20 mf20 mq20 t20) (kv-plan-sink-paging 20 4 64 #f)))
        (check (list s0 mf0 mq0 t0) => '(0 0 0 0))
        (check (list s2 mf2 mq2 t2) => '(2 0 0 0))
        (check (list s20 mf20 mq20 t20) => '(4 0 0 16))))))
