import Application
import Domain

// CommuterData: the app's providers, cache and feeds (spec 1.1, ADR-007).
// S3.1 (Change 41): `TransitProvider` + capabilities, `BrokerProvider`,
// `ResponseCache` (TTL per endpoint, request coalescing), `RequestCounter`
// (diagnostics) and `BoardFeed` (one poller per board, shared). The legacy
// screens keep the app target's `BrokerClient` until their journey moves.
public enum CommuterData {}
