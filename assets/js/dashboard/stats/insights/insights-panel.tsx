import React, { useState, useEffect, useCallback, useMemo } from 'react'
import { useSiteContext } from '../../site-context'
import { useQueryContext } from '../../query-context'
import { get } from '../../api'
import { formatISO } from '../../util/date'

// Types
interface Anomaly {
    metric: string
    value: number
    baseline: number
    deviation: number
    severity: 'low' | 'medium' | 'high' | 'critical'
    direction: 'up' | 'down'
    confidence: number
    trend?: string
    composite_score?: number
}

interface Cause {
    description: string
    confidence: number
}

interface Action {
    id: string
    title: string
    description: string
    priority: number
    impact: 'low' | 'medium' | 'high'
    effort?: 'low' | 'medium' | 'high'
    category?: string
}

interface InsightsData {
    summary: string
    anomalies: Anomaly[]
    causes: Cause[]
    actions: Action[]
}

// Animation keyframes (inject into head)
const injectStyles = () => {
    if (typeof document !== 'undefined' && !document.getElementById('insights-styles')) {
        const style = document.createElement('style')
        style.id = 'insights-styles'
        style.textContent = `
      @keyframes slideIn {
        from { opacity: 0; transform: translateY(20px); }
        to { opacity: 1; transform: translateY(0); }
      }
      @keyframes pulse {
        0%, 100% { opacity: 1; }
        50% { opacity: 0.7; }
      }
      @keyframes shimmer {
        0% { background-position: -200% 0; }
        100% { background-position: 200% 0; }
      }
      .insights-slide-in { animation: slideIn 0.4s ease-out forwards; }
      .insights-pulse { animation: pulse 2s infinite; }
      .insights-shimmer {
        background: linear-gradient(90deg, #e5e7eb 25%, #f3f4f6 50%, #e5e7eb 75%);
        background-size: 200% 100%;
        animation: shimmer 1.5s infinite;
      }
      .dark .insights-shimmer {
        background: linear-gradient(90deg, #374151 25%, #4b5563 50%, #374151 75%);
        background-size: 200% 100%;
      }
      .insights-glass {
        background: rgba(255, 255, 255, 0.7);
        backdrop-filter: blur(12px);
        -webkit-backdrop-filter: blur(12px);
      }
      .dark .insights-glass {
        background: rgba(17, 24, 39, 0.7);
      }
    `
        document.head.appendChild(style)
    }
}

// Severity configurations
const severityConfig = {
    critical: {
        bg: 'bg-gradient-to-r from-red-100 to-red-50 dark:from-red-900/30 dark:to-red-800/20',
        text: 'text-red-700 dark:text-red-300',
        badge: 'bg-red-500 text-white',
        border: 'border-l-red-500',
        icon: '🔴'
    },
    high: {
        bg: 'bg-gradient-to-r from-orange-100 to-orange-50 dark:from-orange-900/30 dark:to-orange-800/20',
        text: 'text-orange-700 dark:text-orange-300',
        badge: 'bg-orange-500 text-white',
        border: 'border-l-orange-500',
        icon: '🟠'
    },
    medium: {
        bg: 'bg-gradient-to-r from-yellow-100 to-yellow-50 dark:from-yellow-900/30 dark:to-yellow-800/20',
        text: 'text-yellow-700 dark:text-yellow-300',
        badge: 'bg-yellow-500 text-white',
        border: 'border-l-yellow-500',
        icon: '🟡'
    },
    low: {
        bg: 'bg-gradient-to-r from-blue-100 to-blue-50 dark:from-blue-900/30 dark:to-blue-800/20',
        text: 'text-blue-700 dark:text-blue-300',
        badge: 'bg-blue-500 text-white',
        border: 'border-l-blue-500',
        icon: '🔵'
    }
}

const impactConfig = {
    high: { color: 'text-emerald-600 dark:text-emerald-400', icon: '⚡' },
    medium: { color: 'text-amber-600 dark:text-amber-400', icon: '💡' },
    low: { color: 'text-gray-600 dark:text-gray-400', icon: '📌' }
}

// Format helpers
const formatMetric = (metric: string) =>
    metric.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase())

const formatNumber = (num: number) =>
    new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 }).format(num)

const formatChange = (change: number) => {
    const prefix = change > 0 ? '+' : ''
    return `${prefix}${change.toFixed(1)}%`
}

// Direction Arrow Component
function DirectionArrow({ direction, size = 'md' }: { direction: 'up' | 'down', size?: 'sm' | 'md' | 'lg' }) {
    const sizeClasses = { sm: 'w-3 h-3', md: 'w-5 h-5', lg: 'w-6 h-6' }
    const colorClass = direction === 'up' ? 'text-emerald-500' : 'text-red-500'

    return (
        <svg
            className={`${sizeClasses[size]} ${colorClass} transition-transform hover:scale-110`}
            fill="none"
            stroke="currentColor"
            viewBox="0 0 24 24"
        >
            {direction === 'up' ? (
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.5} d="M5 10l7-7m0 0l7 7m-7-7v18" />
            ) : (
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.5} d="M19 14l-7 7m0 0l-7-7m7 7V3" />
            )}
        </svg>
    )
}

// Confidence Meter
function ConfidenceMeter({ value }: { value: number }) {
    const percentage = Math.round(value * 100)
    const color = percentage >= 70 ? 'bg-emerald-500' : percentage >= 40 ? 'bg-amber-500' : 'bg-gray-400'

    return (
        <div className="flex items-center gap-2">
            <div className="flex-1 h-1.5 bg-gray-200 dark:bg-gray-700 rounded-full overflow-hidden">
                <div
                    className={`h-full ${color} transition-all duration-500`}
                    style={{ width: `${percentage}%` }}
                />
            </div>
            <span className="text-xs text-gray-500 dark:text-gray-400 font-medium w-8">
                {percentage}%
            </span>
        </div>
    )
}

// Anomaly Card - Premium Design
function AnomalyCard({ anomaly, index }: { anomaly: Anomaly, index: number }) {
    const config = severityConfig[anomaly.severity]

    return (
        <div
            className={`
        insights-slide-in
        ${config.bg} ${config.border}
        border-l-4 rounded-xl p-4 
        hover:shadow-lg transition-all duration-300
        hover:-translate-y-0.5
      `}
            style={{ animationDelay: `${index * 100}ms` }}
        >
            <div className="flex items-start justify-between">
                <div className="flex-1">
                    <div className="flex items-center gap-2 mb-2">
                        <span className="text-lg">{config.icon}</span>
                        <span className={`text-sm font-semibold ${config.text}`}>
                            {formatMetric(anomaly.metric)}
                        </span>
                        <span className={`px-2 py-0.5 text-[10px] font-bold uppercase rounded-full ${config.badge}`}>
                            {anomaly.severity}
                        </span>
                    </div>

                    <div className="flex items-baseline gap-3">
                        <span className="text-2xl font-bold text-gray-900 dark:text-white">
                            {formatNumber(anomaly.value)}
                        </span>
                        <div className="flex items-center gap-1">
                            <DirectionArrow direction={anomaly.direction} size="sm" />
                            <span className={anomaly.direction === 'up' ? 'text-emerald-600 dark:text-emerald-400' : 'text-red-600 dark:text-red-400'}>
                                {formatChange(anomaly.deviation)}
                            </span>
                        </div>
                    </div>

                    <div className="mt-2 text-xs text-gray-500 dark:text-gray-400">
                        Baseline: {formatNumber(anomaly.baseline)}
                        {anomaly.composite_score && ` • Score: ${(anomaly.composite_score * 100).toFixed(0)}`}
                    </div>
                </div>

                {anomaly.confidence && (
                    <div className="w-24">
                        <div className="text-[10px] text-gray-500 dark:text-gray-400 mb-1 text-right">Confidence</div>
                        <ConfidenceMeter value={anomaly.confidence} />
                    </div>
                )}
            </div>
        </div>
    )
}

// Cause Card - Glass Design
function CauseCard({ cause, index }: { cause: Cause, index: number }) {
    return (
        <div
            className="insights-slide-in insights-glass rounded-xl p-4 border border-gray-200 dark:border-gray-700"
            style={{ animationDelay: `${(index + 3) * 100}ms` }}
        >
            <div className="flex items-start gap-3">
                <div className="w-8 h-8 rounded-full bg-gradient-to-br from-indigo-500 to-purple-600 flex items-center justify-center text-white text-sm font-bold flex-shrink-0">
                    {index + 1}
                </div>
                <div className="flex-1">
                    <p className="text-sm text-gray-700 dark:text-gray-300 leading-relaxed">
                        {cause.description}
                    </p>
                    <div className="mt-3">
                        <ConfidenceMeter value={cause.confidence} />
                    </div>
                </div>
            </div>
        </div>
    )
}

// Action Card - Interactive Design
function ActionCard({ action, index }: { action: Action, index: number }) {
    const [isExpanded, setIsExpanded] = useState(false)
    const impact = impactConfig[action.impact]

    return (
        <div
            className="insights-slide-in bg-white dark:bg-gray-800 rounded-xl shadow-sm border border-gray-100 dark:border-gray-700 overflow-hidden hover:shadow-md transition-all duration-300"
            style={{ animationDelay: `${(index + 5) * 100}ms` }}
        >
            <div
                className="p-4 cursor-pointer"
                onClick={() => setIsExpanded(!isExpanded)}
            >
                <div className="flex items-start gap-3">
                    <div className="w-8 h-8 rounded-lg bg-gradient-to-br from-indigo-500 to-purple-600 flex items-center justify-center text-white font-bold flex-shrink-0">
                        {action.priority}
                    </div>
                    <div className="flex-1 min-w-0">
                        <div className="flex items-center gap-2">
                            <h4 className="text-sm font-semibold text-gray-900 dark:text-white truncate">
                                {action.title}
                            </h4>
                        </div>
                        <div className="flex items-center gap-3 mt-1">
                            <span className={`text-xs font-medium ${impact.color}`}>
                                {impact.icon} {action.impact.charAt(0).toUpperCase() + action.impact.slice(1)} Impact
                            </span>
                            {action.effort && (
                                <span className="text-xs text-gray-500">
                                    Effort: {action.effort}
                                </span>
                            )}
                        </div>
                    </div>
                    <svg
                        className={`w-5 h-5 text-gray-400 transition-transform ${isExpanded ? 'rotate-180' : ''}`}
                        fill="none"
                        stroke="currentColor"
                        viewBox="0 0 24 24"
                    >
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
                    </svg>
                </div>
            </div>

            {isExpanded && action.description && (
                <div className="px-4 pb-4 pt-0">
                    <div className="pl-11 border-t border-gray-100 dark:border-gray-700 pt-3">
                        <p className="text-sm text-gray-600 dark:text-gray-400 leading-relaxed">
                            {action.description}
                        </p>
                    </div>
                </div>
            )}
        </div>
    )
}

// Loading Skeleton - Premium
function InsightsSkeleton() {
    return (
        <div className="space-y-4">
            <div className="h-24 insights-shimmer rounded-xl" />
            <div className="grid grid-cols-2 gap-4">
                <div className="h-20 insights-shimmer rounded-xl" />
                <div className="h-20 insights-shimmer rounded-xl" />
            </div>
            <div className="h-16 insights-shimmer rounded-xl" />
        </div>
    )
}

// Empty State - Celebratory
function InsightsEmpty() {
    return (
        <div className="text-center py-12">
            <div className="w-16 h-16 mx-auto mb-4 rounded-full bg-gradient-to-br from-emerald-400 to-green-500 flex items-center justify-center">
                <svg className="w-8 h-8 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.5} d="M5 13l4 4L19 7" />
                </svg>
            </div>
            <h3 className="text-lg font-semibold text-gray-900 dark:text-white mb-2">
                All Systems Normal
            </h3>
            <p className="text-sm text-gray-600 dark:text-gray-400 max-w-xs mx-auto">
                No significant anomalies detected. Your metrics are performing within expected ranges.
            </p>
        </div>
    )
}

// Error State
function InsightsError({ message, onRetry }: { message: string, onRetry: () => void }) {
    return (
        <div className="text-center py-8">
            <div className="w-12 h-12 mx-auto mb-4 rounded-full bg-red-100 dark:bg-red-900/30 flex items-center justify-center">
                <svg className="w-6 h-6 text-red-500" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                </svg>
            </div>
            <p className="text-sm text-gray-600 dark:text-gray-400 mb-4">{message}</p>
            <button
                onClick={onRetry}
                className="px-4 py-2 text-sm font-medium text-indigo-600 hover:text-indigo-500 bg-indigo-50 dark:bg-indigo-900/30 rounded-lg transition-colors"
            >
                Try Again
            </button>
        </div>
    )
}

// Main Component
export default function PremiumInsightsPanel() {
    const site = useSiteContext()
    const { query } = useQueryContext()

    const [insights, setInsights] = useState<InsightsData | null>(null)
    const [loading, setLoading] = useState(true)
    const [error, setError] = useState<string | null>(null)
    const [activeTab, setActiveTab] = useState<'overview' | 'actions'>('overview')

    // Inject CSS animations
    useEffect(() => {
        injectStyles()
    }, [])

    const fetchInsights = useCallback(async () => {
        setLoading(true)
        setError(null)

        try {
            const params: Record<string, string> = { period: query.period || '7d' }

            if (query.from) params.from = formatISO(query.from)
            if (query.to) params.to = formatISO(query.to)

            const data = await get(
                `/api/stats/${encodeURIComponent(site.domain)}/insights`,
                undefined,
                params
            )
            setInsights(data)
        } catch (err) {
            if (err instanceof Error && err.name !== 'AbortError') {
                setError(err.message || 'Failed to load insights')
            }
        } finally {
            setLoading(false)
        }
    }, [site.domain, query.period, query.from, query.to])

    useEffect(() => {
        fetchInsights()
    }, [fetchInsights])

    const hasContent = insights && (insights.anomalies.length > 0 || insights.actions.length > 0)

    const criticalCount = useMemo(() =>
        insights?.anomalies.filter(a => a.severity === 'critical' || a.severity === 'high').length || 0,
        [insights]
    )

    return (
        <div className="w-full md:col-span-2">
            <div className="insights-glass rounded-2xl shadow-xl border border-gray-200 dark:border-gray-700 overflow-hidden">
                {/* Header */}
                <div className="bg-gradient-to-r from-indigo-600 via-purple-600 to-indigo-700 p-6">
                    <div className="flex items-center justify-between">
                        <div className="flex items-center gap-3">
                            <div className="w-10 h-10 rounded-xl bg-white/20 backdrop-blur flex items-center justify-center">
                                <svg className="w-6 h-6 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M9.663 17h4.673M12 3v1m6.364 1.636l-.707.707M21 12h-1M4 12H3m3.343-5.657l-.707-.707m2.828 9.9a5 5 0 117.072 0l-.548.547A3.374 3.374 0 0014 18.469V19a2 2 0 11-4 0v-.531c0-.895-.356-1.754-.988-2.386l-.548-.547z" />
                                </svg>
                            </div>
                            <div>
                                <h2 className="text-lg font-bold text-white">AI Insights</h2>
                                <p className="text-xs text-white/70">Powered by advanced analytics</p>
                            </div>
                        </div>

                        {criticalCount > 0 && (
                            <div className="flex items-center gap-2 px-3 py-1.5 bg-red-500/20 backdrop-blur rounded-full">
                                <span className="w-2 h-2 rounded-full bg-red-400 insights-pulse" />
                                <span className="text-xs font-medium text-white">
                                    {criticalCount} alert{criticalCount > 1 ? 's' : ''}
                                </span>
                            </div>
                        )}
                    </div>

                    {/* Tabs */}
                    {hasContent && (
                        <div className="flex gap-2 mt-4">
                            {(['overview', 'actions'] as const).map(tab => (
                                <button
                                    key={tab}
                                    onClick={() => setActiveTab(tab)}
                                    className={`
                    px-4 py-2 text-sm font-medium rounded-lg transition-all
                    ${activeTab === tab
                                            ? 'bg-white/20 text-white'
                                            : 'text-white/70 hover:text-white hover:bg-white/10'}
                  `}
                                >
                                    {tab === 'overview' ? '📊 Overview' : '⚡ Actions'}
                                </button>
                            ))}
                        </div>
                    )}
                </div>

                {/* Content */}
                <div className="p-6">
                    {loading && <InsightsSkeleton />}

                    {error && <InsightsError message={error} onRetry={fetchInsights} />}

                    {!loading && !error && !hasContent && <InsightsEmpty />}

                    {!loading && !error && insights && hasContent && (
                        <>
                            {/* Summary */}
                            {insights.summary && (
                                <div className="mb-6 p-4 bg-gradient-to-r from-indigo-50 to-purple-50 dark:from-indigo-900/20 dark:to-purple-900/20 rounded-xl border border-indigo-100 dark:border-indigo-800">
                                    <p className="text-sm text-gray-700 dark:text-gray-300 leading-relaxed">
                                        {insights.summary}
                                    </p>
                                </div>
                            )}

                            {activeTab === 'overview' && (
                                <div className="space-y-6">
                                    {/* Anomalies */}
                                    {insights.anomalies.length > 0 && (
                                        <div>
                                            <h3 className="text-sm font-semibold text-gray-700 dark:text-gray-300 mb-3 flex items-center gap-2">
                                                <span className="w-1 h-4 bg-gradient-to-b from-indigo-500 to-purple-500 rounded-full" />
                                                Detected Anomalies
                                            </h3>
                                            <div className="space-y-3">
                                                {insights.anomalies.map((anomaly, idx) => (
                                                    <AnomalyCard key={`${anomaly.metric}-${idx}`} anomaly={anomaly} index={idx} />
                                                ))}
                                            </div>
                                        </div>
                                    )}

                                    {/* Causes */}
                                    {insights.causes.length > 0 && (
                                        <div>
                                            <h3 className="text-sm font-semibold text-gray-700 dark:text-gray-300 mb-3 flex items-center gap-2">
                                                <span className="w-1 h-4 bg-gradient-to-b from-indigo-500 to-purple-500 rounded-full" />
                                                Probable Causes
                                            </h3>
                                            <div className="space-y-3">
                                                {insights.causes.slice(0, 3).map((cause, idx) => (
                                                    <CauseCard key={idx} cause={cause} index={idx} />
                                                ))}
                                            </div>
                                        </div>
                                    )}
                                </div>
                            )}

                            {activeTab === 'actions' && insights.actions.length > 0 && (
                                <div>
                                    <h3 className="text-sm font-semibold text-gray-700 dark:text-gray-300 mb-3 flex items-center gap-2">
                                        <span className="w-1 h-4 bg-gradient-to-b from-indigo-500 to-purple-500 rounded-full" />
                                        Recommended Actions
                                    </h3>
                                    <div className="space-y-3">
                                        {insights.actions.map((action, idx) => (
                                            <ActionCard key={action.id || idx} action={action} index={idx} />
                                        ))}
                                    </div>
                                </div>
                            )}
                        </>
                    )}
                </div>
            </div>
        </div>
    )
}
