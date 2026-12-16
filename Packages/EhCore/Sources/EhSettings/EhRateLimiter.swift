//
//  EhRateLimiter.swift
//  EhCore
//
//  全局速率限制器 — 防止 IP 封禁 (V-08)
//  Token Bucket: API 请求 2 次/秒, burst 3
//  图片页面不经过这里: SpiderQueen 的工作线程池本身就是限流 (对齐 Android)
//

import Foundation

/// 全局速率限制器 — 所有网络请求共享同一实例
/// - API 请求 (EhAPI): `await waitApiSlot()` → token bucket, 2 req/sec, burst 3
public actor EhRateLimiter {
    public static let shared = EhRateLimiter()

    // MARK: - Token Bucket (API)

    /// 桶容量 (burst 上限)
    private let apiBurstCapacity: Double = 3.0
    /// 每秒填充速率 (tokens/sec)
    private let apiRefillRate: Double = 2.0
    /// 当前可用 token 数
    private var apiTokens: Double = 3.0
    /// 上次填充时间
    private var apiLastRefill: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    // MARK: - API Slot

    /// 等待直到可用 API token — 每次调用消耗 1 token
    /// 如果桶空则休眠直到填充足够的 token (带随机抖动防止 thundering herd)
    public func waitApiSlot() async {
        refillApiTokens()

        if apiTokens >= 1.0 {
            apiTokens -= 1.0
            return
        }

        // 计算需要等待的时间
        let deficit = 1.0 - apiTokens
        let waitSeconds = deficit / apiRefillRate
        // 添加 ±20% 随机抖动
        let jitter = waitSeconds * Double.random(in: -0.2...0.2)
        let totalWait = max(0.05, waitSeconds + jitter)

        try? await Task.sleep(nanoseconds: UInt64(totalWait * 1_000_000_000))

        // 休眠后重新填充并消耗
        refillApiTokens()
        apiTokens = max(0, apiTokens - 1.0)
    }

    /// 根据经过的时间填充 token
    private func refillApiTokens() {
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - apiLastRefill
        apiLastRefill = now
        apiTokens = min(apiBurstCapacity, apiTokens + elapsed * apiRefillRate)
    }
}
