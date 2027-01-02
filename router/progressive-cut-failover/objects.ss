;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/progressive-cut-failover/objects
;;; Module:    Router.progressive-cut-failover
;;;
;;; Re-exports `cegar-bitplane-codec.ss` (Law `PCF-1`) and implements:
;;;   - Law `PCF-2`: Fused `VocabQuotient + DFA` Persistent `LM-Head` Epilogue Wave;
;;;   - Law `PCF-3`: `Bucket-3` Ping-Pong Complete Quaternary Cut (`EMUU-KV` +
;;;     Arena SSM + Canonical Pre-RoPE `ingest-log-pos` + Right-Affine `SSM` Layer
;;;     Manifolds) Snapshot & Tombstone-Fenced `< 16` Tail-Token `SIGKILL` Failover;
;;;   - Law `PCF-4`: Selective `1/5` `LeanPoo.FFI` Policy Recertification (`< 400 LOC`).

(import (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 interconnect-ep-read-slice! interconnect-ep-write-slice!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/ssm-manifold
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/types
        "./types.ss"
        "./cegar-bitplane-codec.ss")

(export
  (import: "./types.ss")
  (import: "./cegar-bitplane-codec.ss")
  router-schedule-fused-epilogue-superwave!
  router-snapshot-pingpong-quaternary-cut!
  router-execute-pingpong-sigkill-failover!
  router-recertify-progressive-failover-policy!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Law `PCF-2`: Fused `VocabQuotient + DFA` Persistent Epilogue Super-Wave ──

(def (router-schedule-fused-epilogue-superwave!
       (vq-idx : vocab-quotient-index) (w-flat : :f32vector) (hidden-q : :f32vector)
       dfa-ops: (dfa-ops #f) dfa: (dfa #f) tokenizer: (tok #f)
       dfa-state: (dfa-state 0) max-dfa-span: (max-span 8)
       backbone-body-bytes: (body-bytes 4096) verify-0ulp?: (verify-0ulp? #f)
       proto: (proto RouterProgressiveCutFailoverProto.))
  => router-fused-epilogue-wave-receipt
  (using (q vq-idx :- vocab-quotient-index)
    (let ((full-b (fx* q.vocab-size q.bytes-per-row)))
      (if (and dfa-ops dfa tok (fx>= max-span 2))
        (let* ((out-s32 (make-s32vector max-span 0))
               (dres    (concept-manifold-coalesce-dfa-span!
                          dfa-ops dfa tok q.vocab-size dfa-state max-span out-s32 body-bytes full-b)))
          (if (eq? (concept-dfa-span-result-mode dres) 'coalesced-zero-lmhead)
            (let* ((cnt  (concept-dfa-span-result-span-len dres))
                   (toks (let lp ((i 0) (acc '()))
                           (if (fx>= i cnt) (reverse acc)
                             (lp (fx+ i 1) (cons (s32vector-ref out-s32 i) acc)))))
                   (den  (fxmax 1 (fx* cnt full-b)))
                   (gain (exact->inexact (.call proto shannon-compression-gain den 64))))
              (pcf-record-telemetry! 4 1)
              (make-router-fused-epilogue-wave-receipt
                'coalesced-zero-lmhead-dfa toks 0.0 #t 0 (fx* cnt q.vocab-size)
                q.cold-cluster-cnt 0 64 den gain))
            (router-schedule-fused-epilogue-superwave!
              vq-idx w-flat hidden-q verify-0ulp?: verify-0ulp? proto: proto)))
        (let* ((vres  (vocab-quotient-eval-exact-argmax! vq-idx w-flat hidden-q))
               (wid   (vocab-quotient-step-result-winner-id vres))
               (wval  (vocab-quotient-step-result-winner-logit vres))
               (reval (vocab-quotient-step-result-rows-evaluated vres))
               (chit  (vocab-quotient-step-result-cold-clusters-hit vres))
               (phys  (fxmax 1 (vocab-quotient-step-result-dram-bytes-read vres)))
               (ex?   (if verify-0ulp?
                        (let-values (((fid _fv) (vocab-quotient-full-argmax-f32 w-flat q.vocab-size hidden-q q.hidden-dim)))
                          (fx= wid fid))
                        #t))
               (gain  (exact->inexact (.call proto shannon-compression-gain (fxmax 1 full-b) phys))))
          (pcf-record-telemetry! 5 1)
          (make-router-fused-epilogue-wave-receipt
            (vocab-quotient-step-result-mode vres) (list wid) wval ex?
            reval (fx- q.vocab-size reval) (fx- q.cold-cluster-cnt chit) chit
            phys full-b gain))))))

;; ── Law `PCF-3`: `Bucket-3` Ping-Pong Complete Quaternary Cut & Failover ─────

(def (%u32-put! (buf : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF))
  (void))

(def (%u32-get (buf : :u8vector) (off : :fixnum)) => :fixnum
  (:- (bitwise-ior (u8vector-ref buf off)
                   (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
                   (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
                   (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24))
      :fixnum))

(def (%ssm-layers-wire-bytes (mf : :t)) => :fixnum
  (if (not (edvm-seq-manifold? mf)) 0
    (using (m mf :- edvm-seq-manifold)
      (let ((nl (vector-length m.layer-ssm-manifolds)))
        (let lp ((l 0) (acc 4))
          (if (fx>= l nl) acc
            (let ((sm (vector-ref m.layer-ssm-manifolds l)))
              (if (edvm-ssm-layer-manifold? sm)
                (using (s sm :- edvm-ssm-layer-manifold)
                  (lp (fx+ l 1) (fx+ acc 44 (fx* s.nelem 4))))
                (lp (fx+ l 1) (fx+ acc 4))))))))))

(def (%encode-sigma-cut (arena : emmu-slab-arena) (seq : emmu-seq)
                        (dred-epoch : :fixnum) (retracted-cids : :list)) => :u8vector
  (let* ((nblks (emmu-seq-block-count seq))
         (bpb   (emmu-slab-arena-bytes-per-block arena))
         (sp    (emmu-slab-arena-ssm-pool arena))
         (sid   (emmu-seq-ssm-slot-id seq))
         (ssmb  (if (and (emmu-slab-arena? sp) (fx>= sid 0)) (emmu-slab-arena-bytes-per-block sp) 0))
         (ncids (length retracted-cids))
         (mf    (seq-edvm-manifold seq))
         (mtoks (if (edvm-seq-manifold? mf) (edvm-seq-manifold-max-tokens mf) 0))
         (mfb   (if (fx> mtoks 0) (fx+ 16 (fx* mtoks 16) (%ssm-layers-wire-bytes mf)) 0))
         (tot   (fx+ 32 (fx* ncids 4) (fx* nblks bpb) ssmb mfb))
         (out   (make-u8vector tot 0)))
    (%u32-put! out 0  #x53474D34) (%u32-put! out 4  dred-epoch)
    (%u32-put! out 8  ncids)      (%u32-put! out 12 nblks)
    (%u32-put! out 16 bpb)        (%u32-put! out 20 ssmb)
    (%u32-put! out 24 (emmu-seq-max-blocks seq)) (%u32-put! out 28 mtoks)
    (let clp ((xs retracted-cids) (i 0))
      (when (pair? xs) (%u32-put! out (fx+ 32 (fx* i 4)) (car xs)) (clp (cdr xs) (fx+ i 1))))
    (let* ((kv-off (fx+ 32 (fx* ncids 4))) (tmp (make-u8vector bpb 0)))
      (let blp ((bi 0))
        (when (fx< bi nblks)
          (let ((bid (emmu-seq-block-at seq bi)))
            (when (fx>= bid 0)
              (emmu-slab-read-bytes! arena bid tmp 0 bpb)
              (subu8vector-move! tmp 0 bpb out (fx+ kv-off (fx* bi bpb)))))
          (blp (fx+ bi 1))))
      (when (fx> ssmb 0)
        (let ((stmp (make-u8vector ssmb 0)))
          (emmu-slab-read-bytes! sp sid stmp 0 ssmb)
          (subu8vector-move! stmp 0 ssmb out (fx+ kv-off (fx* nblks bpb)))))
      (when (and (fx> mtoks 0) (edvm-seq-manifold? mf))
        (using (m mf :- edvm-seq-manifold)
          (let* ((moff (fx+ kv-off (fx* nblks bpb) ssmb))
                 (nl   (vector-length m.layer-ssm-manifolds)))
            (%u32-put! out moff m.active-clause-id)
            (%u32-put! out (fx+ moff 4) (bitwise-and m.active-ancestor-mask #xFFFFFFFF))
            (%u32-put! out (fx+ moff 8) (bitwise-and (arithmetic-shift m.active-ancestor-mask -32) #xFFFFFFFF))
            (%u32-put! out (fx+ moff 12) nl)
            (##subu8vector-move! m.clause-ids     0 (fx* mtoks 4) out (fx+ moff 16))
            (##subu8vector-move! m.ancestor-masks 0 (fx* mtoks 8) out (fx+ moff 16 (fx* mtoks 4)))
            (##subu8vector-move! m.ingest-log-pos 0 (fx* mtoks 4) out (fx+ moff 16 (fx* mtoks 12)))
            (let ((soff (fx+ moff 16 (fx* mtoks 16))))
              (%u32-put! out soff nl)
              (let slp ((l 0) (cur (fx+ soff 4)))
                (when (fx< l nl)
                  (let ((sm (vector-ref m.layer-ssm-manifolds l)))
                    (if (not (edvm-ssm-layer-manifold? sm))
                      (begin (%u32-put! out cur 0) (slp (fx+ l 1) (fx+ cur 4)))
                      (using (s sm :- edvm-ssm-layer-manifold)
                        (%u32-put! out cur 1)
                        (%u32-put! out (fx+ cur 4)  s.snh)  (%u32-put! out (fx+ cur 8)  s.shk)
                        (%u32-put! out (fx+ cur 12) s.shv)  (%u32-put! out (fx+ cur 16) s.ck)
                        (%u32-put! out (fx+ cur 20) s.dqkv) (%u32-put! out (fx+ cur 24) s.conv-n)
                        (%u32-put! out (fx+ cur 28) s.nelem)
                        (%u32-put! out (fx+ cur 32) (if (fx< s.running-cid 0) #xFFFFFFFF s.running-cid))
                        (%u32-put! out (fx+ cur 36) (bitwise-and s.running-anc-mask #xFFFFFFFF))
                        (%u32-put! out (fx+ cur 40) (bitwise-and (arithmetic-shift s.running-anc-mask -32) #xFFFFFFFF))
                        (##subu8vector-move! s.running-state 0 (fx* s.nelem 4) out (fx+ cur 44))
                        (slp (fx+ l 1) (fx+ cur 44 (fx* s.nelem 4)))))))))))))
    out))

(def (%restore-manifold-from-cut! (dseq : emmu-seq) (raw : :u8vector) (moff : :fixnum)
                                  (mtoks : :fixnum) (n-layers : :fixnum) (eff-cids : :list))
  (let* ((nt  (fxmax 64 mtoks))
         (nl  (if (fx> mtoks 0) (fxmax 1 (%u32-get raw (fx+ moff 12))) (fxmax 1 n-layers)))
         (mf  (attach-edvm-manifold! dseq (create-edvm-seq-manifold nt nl))))
    (when (and (fx> mtoks 0) (fx<= (fx+ moff 16 (fx* mtoks 16)) (u8vector-length raw)))
      (using (m mf :- edvm-seq-manifold)
        (set! m.active-clause-id (%u32-get raw moff))
        (set! m.active-ancestor-mask
              (bitwise-ior (%u32-get raw (fx+ moff 4))
                           (arithmetic-shift (%u32-get raw (fx+ moff 8)) 32)))
        (##subu8vector-move! raw (fx+ moff 16)                (fx+ moff 16 (fx* mtoks 4))  m.clause-ids 0)
        (##subu8vector-move! raw (fx+ moff 16 (fx* mtoks 4))  (fx+ moff 16 (fx* mtoks 12)) m.ancestor-masks 0)
        (##subu8vector-move! raw (fx+ moff 16 (fx* mtoks 12)) (fx+ moff 16 (fx* mtoks 16)) m.ingest-log-pos 0)
        (let* ((soff (fx+ moff 16 (fx* mtoks 16)))
               (nsl  (if (fx<= (fx+ soff 4) (u8vector-length raw)) (%u32-get raw soff) 0)))
          (let slp ((l 0) (cur (fx+ soff 4)))
            (when (and (fx< l (fxmin nsl nl)) (fx<= (fx+ cur 4) (u8vector-length raw)))
              (if (fx= (%u32-get raw cur) 0)
                (slp (fx+ l 1) (fx+ cur 4))
                (let* ((snh (%u32-get raw (fx+ cur 4)))  (shk (%u32-get raw (fx+ cur 8)))
                       (shv (%u32-get raw (fx+ cur 12))) (ck  (%u32-get raw (fx+ cur 16)))
                       (dq  (%u32-get raw (fx+ cur 20))) (cn  (%u32-get raw (fx+ cur 24)))
                       (nel (%u32-get raw (fx+ cur 28))) (rcr (%u32-get raw (fx+ cur 32)))
                       (rc  (if (= rcr #xFFFFFFFF) -1 rcr))
                       (ram (bitwise-ior (%u32-get raw (fx+ cur 36))
                                         (arithmetic-shift (%u32-get raw (fx+ cur 40)) 32)))
                       (rst (make-f32vector nel 0.0))
                       (nb  (fx* nel 4)))
                  (##subu8vector-move! raw (fx+ cur 44) (fx+ cur 44 nb) rst 0)
                  (vector-set! m.layer-ssm-manifolds l
                               (make-edvm-ssm-layer-manifold
                                 snh shk shv ck dq cn nel rc ram rst '() (make-hash-table-eq)))
                  (slp (fx+ l 1) (fx+ cur 44 nb)))))))))
    (for-each (lambda (cid)
                (when (and (fx> cid 0) (fx< cid 62) (not (edvm-manifold-clause-retracted? mf cid)))
                  (edvm-manifold-dred-retract-clause! mf cid)))
              eff-cids)
    mf))

(def (%merge-cids (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc b))
    (cond ((null? xs) acc) ((memv (car xs) acc) (lp (cdr xs) acc)) (else (lp (cdr xs) (cons (car xs) acc))))))

(def (router-snapshot-pingpong-quaternary-cut!
       (tx-fed : epistemic-federation-runtime) (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       peer-id: (peer-id 'primary-worker) peer-slot: (peer-slot 0)
       dred-epoch: (dred-epoch 0) retracted-clause-ids: (retracted-cids '())
       risk-lcb-mnats: (risk-mnats 25) lineage-cone-mask: (cone-mask #b1111))
  => router-pingpong-cut-ticket
  (let ((sigma (%encode-sigma-cut src-arena src-seq dred-epoch retracted-cids)))
    (let-values (((ok? wslot woff fbytes gen)
                  (epistemic-federation-snapshot-sigma-cut!
                    tx-fed peer-id peer-slot sigma (u8vector-length sigma) risk-mnats cone-mask)))
      (when ok? (pcf-record-telemetry! 6 1))
      (make-router-pingpong-cut-ticket ok? peer-id wslot woff fbytes gen dred-epoch retracted-cids))))

(def (router-execute-pingpong-sigkill-failover!
       (tx-fed : epistemic-federation-runtime) (rx-fed : epistemic-federation-runtime)
       (ticket : router-pingpong-cut-ticket) (standby-ep : weave-peer-handoff-endpoint)
       weave-tenant-id: (tenant-id "tenant-default") weave-domain-u64: (domain-u64 1)
       tail-tokens: (tail-tokens 4) stake-bond: (stake-bond 200)
       tombstone-dred-epoch: (tomb-epoch 0) tombstone-retracted-clauses: (tomb-cids '())
       n-layers: (n-layers 2) src-arena-for-verify: (v-arena #f) src-seq-for-verify: (v-seq #f))
  => router-pingpong-failover-receipt
  (using (tk ticket :- router-pingpong-cut-ticket)
    (using (p standby-ep :- weave-peer-handoff-endpoint)
      (using (wn p.worker-node :- weave-worker-node)
        (if (or (not tk.committed?) (not (emmu-slab-arena? p.arena))
                (not (string=? wn.weave-tenant-id tenant-id))
                (not (= wn.weave-domain-u64 domain-u64)))
          (make-router-pingpong-failover-receipt
            #f 'fail-closed-zero-trust wn.worker-id 0 0 0 0 0
            (fxmax tk.snapshot-dred-epoch tomb-epoch) (%merge-cids tk.retracted-clause-ids tomb-cids) #f #f)
          (begin
            (when (not (eq? tx-fed rx-fed))
              (let ((mirror (make-u8vector tk.frame-wire-bytes 0)))
                (interconnect-ep-read-slice!
                  (epistemic-federation-runtime-primary-ep tx-fed) tk.arena-offset mirror 0 tk.frame-wire-bytes)
                (interconnect-ep-write-slice!
                  (epistemic-federation-runtime-primary-ep rx-fed) tk.arena-offset mirror 0 tk.frame-wire-bytes)))
            (let-values (((ok? nslot ngen verd raw)
                          (epistemic-federation-sigkill-hot-takeover!
                            rx-fed tk.peer-id tk.active-pingpong-slot tk.pingpong-generation
                            tk.frame-wire-bytes tail-tokens stake-bond)))
              (if (or (not ok?) (not (u8vector? raw)) (fx< (u8vector-length raw) 32)
                      (not (= (%u32-get raw 0) #x53474D34)))
                (make-router-pingpong-failover-receipt
                  #f (fed-ingress-verdict-verdict verd) wn.worker-id nslot ngen tk.frame-wire-bytes 0 0
                  (fxmax tk.snapshot-dred-epoch tomb-epoch) (%merge-cids tk.retracted-clause-ids tomb-cids) #f #f)
                (let* ((cepoch (%u32-get raw 4))  (ncids (%u32-get raw 8))
                       (nblks  (%u32-get raw 12)) (bpb   (%u32-get raw 16))
                       (ssmb   (%u32-get raw 20)) (maxb  (fxmax nblks (%u32-get raw 24)))
                       (mtoks  (%u32-get raw 28))
                       (ccids  (let lp ((i 0) (acc '()))
                                 (if (fx>= i ncids) (reverse acc)
                                   (lp (fx+ i 1) (cons (%u32-get raw (fx+ 32 (fx* i 4))) acc)))))
                       (eff-ep (fxmax cepoch tomb-epoch))
                       (eff-cs (%merge-cids ccids tomb-cids))
                       (dseq   (emmu-seq-create p.arena maxb))
                       (kv-off (fx+ 32 (fx* ncids 4))))
                  (let blp ((bi 0))
                    (when (fx< bi nblks)
                      (emmu-seq-append-new-block! dseq)
                      (let ((bid (emmu-seq-ensure-writable-block! dseq bi)))
                        (emmu-slab-write-bytes! p.arena bid raw (fx+ kv-off (fx* bi bpb)) bpb))
                      (blp (fx+ bi 1))))
                  (when (and (fx> ssmb 0) (emmu-slab-arena? (emmu-slab-arena-ssm-pool p.arena)))
                    (let ((ns (emmu-seq-ensure-writable-ssm-slot! dseq)))
                      (when (fx>= ns 0)
                        (emmu-slab-write-bytes!
                          (emmu-slab-arena-ssm-pool p.arena) ns raw (fx+ kv-off (fx* nblks bpb)) ssmb))))
                  (%restore-manifold-from-cut! dseq raw (fx+ kv-off (fx* nblks bpb) ssmb) mtoks n-layers eff-cs)
                  (pcf-record-telemetry! 7 1)
                  (let ((bit? (if (and (emmu-slab-arena? v-arena) (emmu-seq? v-seq))
                                (emuu-seqs-bit-identical? v-arena v-seq p.arena dseq) #t)))
                    (make-router-pingpong-failover-receipt
                      #t 'mounted-bucket3-zero-reprefill wn.worker-id nslot ngen
                      tk.frame-wire-bytes 0 tail-tokens eff-ep eff-cs bit? dseq)))))))))))

;; ── Law `PCF-4`: Selective `1/5` `LeanPoo.FFI` Policy Recertification ────────

(def (router-recertify-progressive-failover-policy!
       obl-table (new-margin-scale-bp : :fixnum) (new-max-tail-toks : :fixnum)
       proto: (proto RouterProgressiveCutFailoverProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-failover-touch) :fixnum))
         (admit?  (and (fx>= new-margin-scale-bp 20000)
                       (fx>  new-max-tail-toks 0)
                       (fx<= new-max-tail-toks 15)))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend (if admit? pend 0))))
    (values (and admit? (fx= pend touch-m) (fx= cert full-m)) pend cert)))
