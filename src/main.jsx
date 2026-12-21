import React from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import { upgradeGuestStorage } from './sync/guestUpgrade.js'
import { loadRuntimeConfig } from './startupRecovery.js'
import StartupRecoveryScreen from './StartupRecoveryScreen.jsx'

class ErrorBoundary extends React.Component {
  constructor(props) {
    super(props)
    this.state = { hasError: false, error: null }
  }

  static getDerivedStateFromError(error) {
    return { hasError: true, error }
  }

  componentDidCatch(error, errorInfo) {
    console.error('App Crash Caught:', error, errorInfo)
  }

  render() {
    if (this.state.hasError) {
      return (
        <StartupRecoveryScreen
          error={this.state.error}
          onRetry={() => {
            this.setState({ hasError: false, error: null })
            window.location.reload()
          }}
        />
      )
    }

    return this.props.children
  }
}

const root = createRoot(document.getElementById('root'))

async function bootApp() {
  try {
    const runtimeConfig = await loadRuntimeConfig()
    window.__TRAVELPLANER_CONFIG__ = runtimeConfig
    try {
      await upgradeGuestStorage(localStorage)
    } catch {
      root.render(<main role="alert">기기 저장 공간을 확인할 수 없습니다. 기존 자료를 보호하려면 사이트 데이터를 지우지 말고 저장 공간과 브라우저 설정을 확인해 주세요.
        <button onClick={() => window.location.reload()}>다시 시도</button></main>)
      return
    }
    const { default: App } = await import('./App.jsx')

    root.render(
      <ErrorBoundary>
        <App />
      </ErrorBoundary>,
    )
  } catch (error) {
    root.render(<StartupRecoveryScreen error={error} onRetry={bootApp} />)
  }
}

bootApp()

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js').catch(() => {})
  })
}
