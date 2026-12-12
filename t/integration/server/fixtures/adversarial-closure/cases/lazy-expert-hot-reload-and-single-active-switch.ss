;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture: Multi-Shard Lazy Expert Loading,
;;; Dynamic Mix/Remove-Mix C4 Eviction, Generation-Fenced Expert Hot-Reload,
;;; and Single-Active / On-Demand Hibernate Track Switching (`REQ-DELC-27`, `RT-70 .. RT-75`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .def .call .mix)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector-range)
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-expert-hot-reload
        :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
        :tao3k/kontinuum/runtime/emmu-kv/layer-slice-extents
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/residency/expert-mixin
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher)

(export lazy-expert-hot-reload-and-single-active-switch-test)

;; Minimal binary GGUF v3 shard writer for deterministic multi-shard CI tests.
(def (%write-u32-le p v)
  (write-u8 (bitwise-and v #xFF) p)
  (write-u8 (bitwise-and (arithmetic-shift v -8) #xFF) p)
  (write-u8 (bitwise-and (arithmetic-shift v -16) #xFF) p)
  (write-u8 (bitwise-and (arithmetic-shift v -24) #xFF) p))

(def (%write-u64-le p v)
  (%write-u32-le p (bitwise-and v #xFFFFFFFF))
  (%write-u32-le p (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

(def (%write-gguf-str p (s : :string))
  (let ((bv (string->bytes s)))
    (%write-u64-le p (u8vector-length bv))
    (write-subu8vector bv 0 (u8vector-length bv) p)))

(def (%write-synth-gguf-shard! path tensor-specs)
  ;; tensor-specs: list of `(list name n-elems payload-u8)` (F32, type 0)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (p)
      (%write-u32-le p #x46554747) ; "GGUF"
      (%write-u32-le p 3)
      (%write-u64-le p (length tensor-specs))
      (%write-u64-le p 0)          ; 0 KV entries
      (let ((rel-off 0))
        (for-each
          (lambda (sp)
            (let ((name (car sp)) (ne (cadr sp)) (pay (caddr sp)))
              (%write-gguf-str p name)
              (%write-u32-le p 1)
              (%write-u64-le p ne)
              (%write-u32-le p 0)  ; F32
              (%write-u64-le p rel-off)
              (set! rel-off (+ rel-off (u8vector-length pay)))))
          tensor-specs))
      ;; Flush & align data section to 32 bytes
      (force-output p)
      (let* ((pos (output-port-byte-position p))
             (pad (modulo (- 32 (modulo pos 32)) 32)))
        (do ((i 0 (fx+ i 1))) ((fx>= i pad)) (write-u8 0 p)))
      (for-each
        (lambda (sp)
          (let ((pay (caddr sp)))
            (write-subu8vector pay 0 (u8vector-length pay) p)))
        tensor-specs))))

(def lazy-expert-hot-reload-and-single-active-switch-test
  (test-suite "Adversarial Fixture: Multi-Shard Lazy Experts, Mix/Remove-Mix, Hot-Reload & Single-Active Switch (REQ-DELC-27)"

    (test-case "RT-70: Multi-shard GGUF discovery, per-shard slab read, and multi-shard cold-tail accounting"
      (let* ((dir (string-append "/tmp/kont-rt70-shards-" (number->string (##os-getpid))))
             (s1  (path-expand "model-00001-of-00002.gguf" dir))
             (s2  (path-expand "model-00002-of-00002.gguf" dir))
             (p0  (make-u8vector 64 #x11))
             (p1  (make-u8vector 64 #x22))
             (p2  (make-u8vector 64 #x33))
             (p3  (make-u8vector 64 #x44))
             (p4  (make-u8vector 64 #x55))
             (p5  (make-u8vector 64 #x66)))
        (try
          (create-directory* dir)
          (%write-synth-gguf-shard! s1
            (list (list "token_embd.weight" 16 p0)
                  (list "blk.0.ffn_gate_exps.weight" 16 p0)
                  (list "blk.0.ffn_up_exps.weight"   16 p1)
                  (list "blk.0.ffn_down_exps.weight" 16 p2)))
          (%write-synth-gguf-shard! s2
            (list (list "blk.1.ffn_gate_exps.weight" 16 p3)
                  (list "blk.1.ffn_up_exps.weight"   16 p4)
                  (list "blk.1.ffn_down_exps.weight" 16 p5)))
          ;; Directory auto-discovery + multi-shard indexing
          (let ((idx (gguf-index-model-extents dir)))
            (check (hash-table? idx) => #t)
            (check (hash-get idx "shard_count") => 2)
            (check (> (hash-get idx "file_size") (+ (file-size s1) 0)) => #t)
            ;; Verify both shard 0 (layer 0) and shard 1 (layer 1) extents are indexed & readable!
            (let ((ctx (lazy-model-attach-ctx idx 2 8 8 2 1 4096 (hash-get idx "file_size") (* 64 1024 1024) 0 1 1)))
              (check (lazy-overclock-ctx? ctx) => #t)
              (check (lazy-model-slot-segment-count ctx 0 0) => 3)
              (check (lazy-model-slot-segment-count ctx 1 1) => 3)
              (let-values (((buf len dg) (lazy-model-export-slab-u8 ctx 1 1)))
                (check (u8vector? buf) => #t)
                (check (= len 96) => #t)
                ;; Shard 2 bytes must match #x44 / #x55 / #x66!
                (check (u8vector-ref buf 0) => #x44)
                (check (u8vector-ref buf 32) => #x55)
                (check (u8vector-ref buf 64) => #x66)
                (check (> dg 0) => #t))
              (lazy-overclock-destroy! ctx))
            ;; Multi-shard layer-slice cold-tail accounting covers shard 2!
            (let ((ltbl (build-layer-slice-extents dir 2)))
              (check (not (not ltbl)) => #t)
              (check (> (layer-extents-cold-tail-bytes ltbl 1) 0) => #t)
              (check (>= (layer-extents-cold-tail-bytes ltbl 2)
                         (layer-extents-cold-tail-bytes ltbl 1)) => #t)))
          ;; Real-disk check when local 30 GiB multi-shard Qwen4-35B-A3B exists (header-only O(1) ms, 0 weight RAM!)
          ;; Proves emergent floor fits strictly inside a 5 GiB single-machine floor & reads a real expert slab on demand!
          (let ((real-35b "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B"))
            (when (file-exists? real-35b)
              (let* ((ridx (gguf-index-model-extents real-35b))
                     (rep  (lazy-model-physical-floor-report ridx 40 2048 248320 256 4096 (hash-get ridx "file_size") 0 1))
                     (fl-b (hash-get rep "emergent_floor_bytes"))
                     (ctx35 (lazy-model-attach-ctx ridx 40 2048 248320 256 8 4096 (hash-get ridx "file_size") (* 5 1024 1024 1024) 0 1 1)))
                (check (hash-table? ridx) => #t)
                (check (hash-get ridx "shard_count") => 2)
                (check (> (hash-get ridx "file_size") (* 25 1024 1024 1024)) => #t)
                (check (< fl-b (* 5 1024 1024 1024)) => #t)
                (check (lazy-overclock-ctx? ctx35) => #t)
                (let-values (((b35 l35 d35) (lazy-model-export-slab-u8 ctx35 39 0)))
                  (check (u8vector? b35) => #t)
                  (check (> l35 0) => #t)
                  (check (> d35 0) => #t))
                (lazy-overclock-destroy! ctx35))))
          (finally
            (with-catch void (lambda () (delete-file s1)))
            (with-catch void (lambda () (delete-file s2)))
            (with-catch void (lambda () (delete-directory dir)))))))

    (test-case "RT-71 + Dynamic Mix/Remove-Mix: C4 precedence eviction protects floor & pinned experts"
      (let* ((stratum (build-model-expert-stratum 1 6 1))
             (h       (c4-lazy-handle-create stratum 1 6 4096 (* 16 4096) (* 2 4096) 1))
             (ctx     (c4-lazy-handle-ctx h))
             (tbl     (create-moe-strata-table 1 6 4096 (* 4 4096) (* 6 4096))))
        (try
          (moe-strata-bind-overclock-ctx! tbl ctx)
          (check (> (c4-lazy-handle-bootstrap-floor! h) 0) => #t)
          ;; Floor anchor (`exp-l0-e0`) CANNOT be remove-mixed!
          (let-values (((st _rem) (c4-lazy-handle-remove-mix-expert! h 'exp-l0-e0)))
            (check st => 'floor-protected))
          ;; Mix a new dynamic specialization at the C4 head
          (let-values (((st _p) (c4-lazy-handle-mix-expert! h 'exp-l0-e5 0 5 "leaf-spec")))
            (check st => 'mixed))
          (check (car (c4-lazy-handle-unload-order h)) => 'exp-l0-e5)
          ;; Pin `exp-l0-e5`: remove-mix MUST refuse (`'pinned-active`) and pop-weakest skips it!
          (check (c4-lazy-handle-pin! h 'exp-l0-e5) => #t)
          (let-values (((st _rem) (c4-lazy-handle-remove-mix-expert! h 'exp-l0-e5)))
            (check st => 'pinned-active))
          (let-values (((st rem) (c4-lazy-handle-pop-weakest-expert! h)))
            (check st => 'removed)
            (check (not (eq? (car rem) 'exp-l0-e5)) => #t)
            (check (not (eq? (car rem) 'exp-l0-e0)) => #t))
          ;; Unpin `exp-l0-e5`, then remove-mix succeeds cleanly
          (check (c4-lazy-handle-unpin! h 'exp-l0-e5) => #t)
          (let-values (((st rem) (c4-lazy-handle-remove-mix-expert! h 'exp-l0-e5)))
            (check st => 'removed)
            (check (car rem) => 'exp-l0-e5))
          ;; `moe-strata-reclaim-c4-precedence!` respects Tri-Domain QSBR GPU fence & evicts dynamic leaf BEFORE floor rank 0
          (moe-strata-set-quiescent-epochs! tbl 100 100)
          (let ((r0 (moe-strata-pin-lookahead-receipt! tbl 0 (vector 0 2 4))))
            (moe-strata-unpin-receipt! tbl 0 r0)
            ;; Advance bound `lazy-overclock-ctx` GPU fence past slot retire epoch (`> 1`)
            (lazy-model-record-wave! ctx "metal")
            (lazy-model-record-wave! ctx "metal")
            (lazy-model-record-wave! ctx "metal")
            (check (moe-strata-reclaim-c4-precedence! tbl 1 #f 200 200) => 1)
            ;; Floor slot 0 must STILL be hot (rank 0 protected!)
            (check (strata-word-tier (atomic-fxbox-ref (vector-ref (moe-strata-table-entries tbl) 0) (memory-order acquire)))
                   => +strata-hot+))
          (finally
            (moe-strata-close! tbl)
            (c4-lazy-handle-destroy! h)))))

    (test-case "RT-72 + RT-73: Pinned-safe sync-hot-pool, post-close freeze, and generation/digest-fenced hot-reload"
      (let* ((dir (string-append "/tmp/kont-rt73-hr-" (number->string (##os-getpid))))
             (s1  (path-expand "tiny.gguf" dir))
             (p0  (make-u8vector 64 #x10))
             (p1  (make-u8vector 64 #x20))
             (p2  (make-u8vector 64 #x30)))
        (try
          (create-directory* dir)
          (%write-synth-gguf-shard! s1
            (list (list "blk.0.ffn_gate_exps.weight" 16 p0)
                  (list "blk.0.ffn_up_exps.weight"   16 p1)
                  (list "blk.0.ffn_down_exps.weight" 16 p2)))
          (let* ((idx (gguf-index-model-extents s1))
                 (ctx (lazy-model-attach-ctx idx 1 8 8 2 1 4096 (file-size s1) (* 16 1024 1024) 0 1 1)))
            (check (lazy-overclock-ctx? ctx) => #t)
            ;; Set C4 ranks: expert 0 = floor (0), expert 1 = dynamic leaf (2)
            (lazy-set-c4-rank! ctx 0 0 0)
            (lazy-set-c4-rank! ctx 0 1 2)
            ;; Allocate lane-0 hot-pool budget for exactly 1 expert slab
            (let ((eb (lazy-overclock-ctx-expert-bytes ctx)))
              (check (lazy-alloc-overclock! ctx 0 eb) => 1)
              (check (lazy-load-expert! ctx 0 1) => 1)
              ;; Corrupt digest rejected fail-closed
              (let* ((upd (make-u8vector 96 #xAB))
                     (dg  (fnv64-u8vector-range upd 0 96)))
                (let-values (((st g) (lazy-model-hot-reload-expert-slab! ctx 0 1 upd 96 (+ dg 1))))
                  (check st => 'digest-mismatch)
                  (check g => 0))
                ;; Wrong size rejected fail-closed
                (let-values (((st g) (lazy-model-hot-reload-expert-slab! ctx 0 1 (make-u8vector 32 1) 32 0)))
                  (check st => 'size-mismatch)
                  (check g => 0))
                ;; Pin expert 1 -> hot-reload MUST reject `'pinned-active`
                (check (lazy-pin-expert! ctx 0 1) => 1)
                (let-values (((st _g) (lazy-model-hot-reload-expert-slab! ctx 0 1 upd 96 dg)))
                  (check st => 'pinned-active))
                ;; Unpin -> hot-reload succeeds (`gen = 1`), 0-ULP verifier passes with override digest!
                (check (lazy-unpin-expert! ctx 0 1) => 1)
                (let-values (((st g) (lazy-model-hot-reload-expert-slab! ctx 0 1 upd 96 dg)))
                  (check st => 'reloaded)
                  (check g => 1))
                (check (lazy-model-expert-reload-gen ctx 0 1) => 1)
                (check (lazy-model-verify-hot-pool-0ulp? ctx) => #t)
                ;; Pin hot-pool slab 1 -> `lazy-model-sync-hot-pool!` MUST NOT evict it (`RT-72`!)
                (check (lazy-pin-expert! ctx 0 1) => 1)
                (lazy-shed-overclock! ctx eb)
                (lazy-model-sync-hot-pool! ctx)
                (check (lazy-model-slot-in-hot-pool? ctx 0 1) => #t)
                ;; Unpin slab 1 -> hot-reloading expert 0 auto-evicts C4 weak leaf 1 to stay within 1-slot budget!
                (check (lazy-unpin-expert! ctx 0 1) => 1)
                (let* ((upd0 (make-u8vector 96 #xCD))
                       (dg0  (fnv64-u8vector-range upd0 0 96)))
                  (let-values (((st0 g0) (lazy-model-hot-reload-expert-slab! ctx 0 0 upd0 96 dg0 #t)))
                    (check st0 => 'reloaded)
                    (check g0 => 1)
                    (check (lazy-model-slot-in-hot-pool? ctx 0 0) => #t)
                    (check (lazy-model-slot-in-hot-pool? ctx 0 1) => #f)))
                ;; Destroy freezes all subsequent hot-reloads & syncs fail-closed (`RT-72`)
                (lazy-overclock-destroy! ctx)
                (let-values (((st _g) (lazy-model-hot-reload-expert-slab! ctx 0 0 upd 96 dg)))
                  (check st => 'closed))
                (check (lazy-model-sync-hot-pool! ctx) => 0))))
          (finally
            (with-catch void (lambda () (delete-file s1)))
            (with-catch void (lambda () (delete-directory dir)))))))

    (test-case "RT-75: Single-Active Track-Switch Coordinator enforces active<=1, borrow drain & nominal-only rehydrate"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy.
                                              live-avail-mib: 14000))
             (sw  (make-single-active-track-switcher gov))
             (pri-hibs 0) (pri-rehs 0) (aux-hibs 0) (aux-rehs 0)
             (pri-active? #t) (aux-active? #f) (evicts 0)
             (pspec (make-floor-model-spec 'primary-gen 'primary 2560 0 512 2560))
             (aspec (make-floor-model-spec 'aux-decision 'aux 2048 0 0 2048)))
        (try
          (host-os-set-memory-probe-override! (lambda () (values 32768 14000 'nominal)))
          (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov pspec)) => #t)
          (check (track-switcher-register-track! sw 'primary-gen 'primary
                   (lambda () (set! pri-hibs (fx+ pri-hibs 1)) (set! pri-active? #f) #t)
                   (lambda () (set! pri-rehs (fx+ pri-rehs 1)) (set! pri-active? #t) #t)
                   (lambda () (set! evicts (fx+ evicts 1)) 128)
                   #t) => #t)
          ;; Refuses registering a second simultaneously-active track (`active_gpu_tracks <= 1`)!
          (check (track-switcher-register-track! sw 'aux-decision 'aux
                   (lambda () (set! aux-hibs (fx+ aux-hibs 1)) (set! aux-active? #f) #t)
                   (lambda () (set! aux-rehs (fx+ aux-rehs 1)) (set! aux-active? #t) #t)
                   #f #t) => #f)
          ;; Register aux as standby (`initially-active? = #f`)
          (check (track-switcher-register-track! sw 'aux-decision 'aux
                   (lambda () (set! aux-hibs (fx+ aux-hibs 1)) (set! aux-active? #f) #t)
                   (lambda () (set! aux-rehs (fx+ aux-rehs 1)) (set! aux-active? #t) #t)
                   #f #f) => #t)
          ;; Borrow on primary blocks switch (`'outgoing-track-borrowed`)!
          (check (floor-governor-acquire-wave-borrow! gov 'model 'primary-gen) => #t)
          (let-values (((ok? rsn) (track-switcher-activate! sw 'aux-decision)))
            (check ok? => #f)
            (check rsn => 'outgoing-track-borrowed)
            (check (track-switcher-active-track sw) => 'primary-gen))
          ;; Release borrow -> switch primary -> aux succeeds (evicts lazy experts, hibernates primary, rehydrates aux)
          (check (floor-governor-release-wave-borrow! gov 'model 'primary-gen) => #t)
          (let-values (((ok? rsn) (track-switcher-activate! sw 'aux-decision)))
            (check ok? => #t)
            (check rsn => 'switched)
            (check pri-active? => #f)
            (check aux-active? => #t)
            (check (track-switcher-active-track sw) => 'aux-decision)
            (check (track-switcher-active-count sw) => 1)
            (check (>= evicts 1) => #t))
          ;; Critical host pressure during switch back -> hibernates aux, REFUSES mounting primary (`active == 0`)!
          (host-os-set-memory-probe-override! (lambda () (values 32768 0 'critical)))
          (let-values (((ok? rsn) (track-switcher-activate! sw 'primary-gen)))
            (check ok? => #f)
            (check rsn => 'host-pressure-denied)
            (check aux-active? => #f)
            (check pri-active? => #f)
            (check (track-switcher-active-count sw) => 0))
          ;; Restore nominal pressure -> primary rehydrates cleanly!
          (host-os-set-memory-probe-override! (lambda () (values 32768 14000 'nominal)))
          (let-values (((ok? rsn) (track-switcher-activate! sw 'primary-gen)))
            (check ok? => #t)
            (check rsn => 'switched)
            (check pri-active? => #t)
            (check (track-switcher-active-track sw) => 'primary-gen))
          ;; Close freezes switcher fail-closed
          (check (track-switcher-close! sw) => #t)
          (let-values (((ok? rsn) (track-switcher-activate! sw 'aux-decision)))
            (check ok? => #f)
            (check rsn => 'closed))
          (finally
            (host-os-set-memory-probe-override! #f)
            (track-switcher-close! sw)
            (floor-governor-close! gov)))))))
