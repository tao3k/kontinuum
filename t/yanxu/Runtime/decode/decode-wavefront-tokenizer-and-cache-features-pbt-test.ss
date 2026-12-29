;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the six converged runtime Yuanxu Features:
;;;   1. `(decode +gguf-tokenizer)`
;;;   2. `(decode +wavefront-runtime)`
;;;   3. `(decode +spine-lda-wavefront)`
;;;   4. `(decode +core-schedulers)`
;;;   5. `(emmu-kv +pingpong-lfu)`
;;;   6. `(emmu-kv +mesh-emmu-cache)`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/types
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/interface gt.)
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/types
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/interface wfr.)
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/types
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/interface slda.)
        :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/types
        :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/schedulers
        :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/core-schedulers/interface cs.)
        :tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/types
        :tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/lfu
        :tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/pingpong-lfu/interface ppl.)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/types
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/interface mec.))

(export decode-wavefront-tokenizer-and-cache-features-pbt-test)

(def decode-wavefront-tokenizer-and-cache-features-pbt-test
  (test-suite "decode-wavefront-tokenizer-and-cache-features-pbt-test"
    (test-case "decode +gguf-tokenizer feature contract, cache stats and fail-closed open"
      (check (equal? (.@ gt.Feature requires) '()) => #t)
      (check (eq? (.@ DecodeGgufTokenizerExports feature) 'decode-gguf-tokenizer) => #t)
      (let ((iface (.@ DecodeGgufTokenizerExports gguf-tokenizer-iface)))
        (check (GgufTokenizerIface? iface) => #t)
        (let ((st (GgufTokenizerIface-cache-stats iface)))
          (check (pair? st) => #t)
          (check (pair? (assoc 'entries st)) => #t))
        (check (with-catch (lambda (_) 'rejected)
                 (lambda ()
                   (GgufTokenizerIface-open-tokenizer iface "/nonexistent/path/missing.gguf")))
               => 'rejected)))

    (test-case "decode +wavefront-runtime and +spine-lda-wavefront feature contracts and L2 drift"
      (check (equal? (.@ wfr.Feature requires) '(wavefront/expert-planner)) => #t)
      (check (eq? (.@ DecodeWavefrontRuntimeExports feature) 'decode-wavefront-runtime) => #t)
      (check (WavefrontRuntimeIface? (.@ DecodeWavefrontRuntimeExports wavefront-runtime-iface)) => #t)
      (check (equal? (.@ slda.Feature requires) '(wavefront/expert-planner wavefront/wavefront-runtime)) => #t)
      (check (eq? (.@ DecodeSpineLdaWavefrontExports feature) 'decode-spine-lda-wavefront) => #t)
      (let ((iface (.@ DecodeSpineLdaWavefrontExports spine-lda-wavefront-iface)))
        (check (SpineLdaWavefrontIface? iface) => #t)
        (check (= (SpineLdaWavefrontIface-l2-drift-milli iface 100.0 100.0) 0) => #t)
        (check (= (SpineLdaWavefrontIface-l2-drift-milli iface 100.0 105.0) 50) => #t)
        (check (= (SpineLdaWavefrontIface-l2-drift-milli iface 0.0 1.0) 1000) => #t)
        (check (SpineLdaWavefrontIface-contract-admitted?
                 iface 0 0 128 20 995 80 1 32 1 0) => #t)
        (check (SpineLdaWavefrontIface-contract-admitted?
                 iface 0 0 128 20 995 80 1 32 1 1) => #f)))

    (test-case "decode +core-schedulers feature contract: fiber HDS beam, O(1) Radix TTL and PLAS"
      (check (equal? (.@ cs.Feature requires) '()) => #t)
      (check (eq? (.@ DecodeCoreSchedulersExports feature) 'decode-core-schedulers) => #t)
      (let* ((iface (.@ DecodeCoreSchedulersExports core-schedulers-iface))
             (leaf-a (make-hds-node #t 10 '#() "a"))
             (leaf-b (make-hds-node #t 20 '#() "b"))
             (leaf-c (make-hds-node #t 30 '#() "c"))
             (branch-l (make-hds-node #f -1 (vector leaf-a leaf-b) "left"))
             (branch-r (make-hds-node #f -1 (vector leaf-c) "right"))
             (root (make-hds-node #f -1 (vector branch-l branch-r) "root"))
             (score-fn (lambda (node _children)
                         (cond
                           ((equal? (hds-node-label node) "root")
                            (values '#(0.05 0.30 0.65) 0.90))
                           ((equal? (hds-node-label node) "left")
                            (values '#(0.05 0.40 0.55) 0.90))
                           ((equal? (hds-node-label node) "right")
                            (values '#(0.05 0.95) 0.95))
                           (else
                            (values '#(0.95) 0.10))))))
        (check (CoreSchedulersIface? iface) => #t)
        ;; HDS hierarchical decision tree beam search
        (let-values (((best-id escaped? joint-p depth expanded beam2-cnt)
                      (CoreSchedulersIface-hds-decide-hier
                        iface root score-fn +default-hds-beam-policy+)))
          (check (= best-id 30) => #t)
          (check (not escaped?) => #t)
          (check (> joint-p 0.50) => #t)
          (check (> depth 0) => #t)
          (check (> expanded 0) => #t)
          (check (>= beam2-cnt 0) => #t))
        ;; O(1) Radix prefix cache with TTL pin guard
        (let ((rc (CoreSchedulersIface-make-radix-cache iface 8)))
          (CoreSchedulersIface-radix-insert! iface rc 101 1 1000)
          (CoreSchedulersIface-radix-insert! iface rc 202 2 1005)
          (check (= (CoreSchedulersIface-radix-live-entries iface rc) 2) => #t)
          (check (= (CoreSchedulersIface-radix-lookup! iface rc 101 1010) 1) => #t)
          (CoreSchedulersIface-radix-pin-ttl! iface rc 101 1010 500)
          ;; Pinned entry is not evicted before TTL expires; unpinned 202 is evicted
          (let ((ev (CoreSchedulersIface-radix-evict-lru! iface rc 1100 1)))
            (check (= ev 1) => #t)
            (check (= (CoreSchedulersIface-radix-live-entries iface rc) 1) => #t)
            (check (= (CoreSchedulersIface-radix-lookup! iface rc 101 1105) 1) => #t))
          ;; Once TTL expires (2000 >= 1010+500), entry 101 is evicted cleanly
          (let ((ev2 (CoreSchedulersIface-radix-evict-lru! iface rc 2000 1)))
            (check (= ev2 1) => #t)
            (check (= (CoreSchedulersIface-radix-live-entries iface rc) 0) => #t))
          ;; Direct release removes entry immediately
          (CoreSchedulersIface-radix-insert! iface rc 303 3 2100)
          (check (CoreSchedulersIface-radix-release! iface rc 303) => #t)
          (check (= (CoreSchedulersIface-radix-live-entries iface rc) 0) => #t))
        ;; PLAS vs FIFO advantage (> 1.0x -> > 100)
        (let ((ratio-x100 (CoreSchedulersIface-plas-bench-vs-fifo-x100 iface 4 12 4)))
          (check (> ratio-x100 100) => #t))))

    (test-case "emmu-kv +pingpong-lfu feature contract and interface binding"
      (check (equal? (.@ ppl.Feature requires) '()) => #t)
      (check (eq? (.@ EmmuKvPingpongLfuExports feature) 'emmu-kv-pingpong-lfu) => #t)
      (check (PingpongLfuIface? (.@ EmmuKvPingpongLfuExports pingpong-lfu-iface)) => #t))

    (test-case "emmu-kv +mesh-emmu-cache feature contract, interface and admission gate"
      (check (equal? (.@ mec.Feature requires) '(emmu-kv/spectral-basis)) => #t)
      (check (eq? (.@ EmmuKvMeshEmmuCacheExports feature) 'emmu-kv-mesh-emmu-cache) => #t)
      (let ((iface (.@ EmmuKvMeshEmmuCacheExports mesh-emmu-cache-iface)))
        (check (MeshEmmuCacheIface? iface) => #t)
        ;; Valid contract tuple admitted; zero native-only rejected fail-closed
        (check (MeshEmmuCacheIface-contract-admitted?
                 iface 1 1 8 4 2 2 2 1 0 1 2 0 1 4 2 0 0 256 256 16384) => #t)
        (check (MeshEmmuCacheIface-contract-admitted?
                 iface 0 1 8 4 2 2 2 1 0 1 2 0 1 4 2 0 0 256 256 16384) => #f)))

    (test-case "all six superseded server/http-plane/features/cluster-gateway files deleted with zero forwarding shims"
      (for-each
        (lambda (rel)
          (check (not (file-exists? rel)) => #t))
        '("server/http-plane/features/cluster-gateway/gguf-tokenizer.ss"
          "server/http-plane/features/cluster-gateway/scheme-wavefront-runtime.ss"
          "server/http-plane/features/cluster-gateway/spine-lda-wavefront.ss"
          "server/http-plane/features/cluster-gateway/scheme-core-schedulers.ss"
          "server/http-plane/features/cluster-gateway/scheme-pingpong-lfu.ss"
          "server/http-plane/features/cluster-gateway/mesh-emmu-cache.ss")))))
