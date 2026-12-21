import { LinkShareDialog, SharedEditNotices } from './LinkSharing.jsx';
import { isSharedSchedule, publicSchedule } from './sharedSchedule.js';
import {
  attachLink, canRemoveTrip, detachLink, exchangeSchedule, finishExchange, mergeTripEdits, privateCopy, revokeLink,
  publishLink, removedPlaces, resolveShare, restoreLinkMetadata
} from './sync/tripEdits.js';
import { withTripLock } from './sync/tripLock.js';
import { MAX_BACKUP_BYTES, planTripRestore, readTripBackup } from './tripBackupImport';
import {
  copyLocalMedia, getPrivateCloudTrip, removeAccountMedia, localReservationOwners, localTripMedia, persistBackupMedia, portableTrip, tripWithoutMedia
} from './portableMedia';
// Build Version: v1.2.2-build-trigger-fix
import React, { lazy, Suspense, useState, useRef, useEffect, useMemo, useCallback } from 'react';
import { createPortal } from 'react-dom';
import { Heart, Search, Calendar, MapPin, Navigation, Star, PlusCircle, Trash2, AlertCircle, Wallet, ChevronRight, ChevronUp, ChevronDown, Plane, Menu, X, Compass, Plus, Edit2, Share2, Users, Copy, Check, Clock, Upload, Clipboard, LocateFixed, Download, Bell, FileText, Mail, Lock, Eye, EyeOff, WifiOff, Link2, LockKeyhole, Route } from 'lucide-react';
import { authStorageKey, supabase } from './supabaseClient';
import { allowLegacyGuestStorage, clearAccountStorage, guestImportSource, storageKeys, verifiedLegacyLinks } from './sync/accountStorage.js';
import { getBottomNavigationItems, getMobileViewModeSheetMode } from './mobileSidebar';
import { createNavigationHistoryState, getDefaultNavigationState, getMemoryPlaceNavigationSelection, getMobileRootPresentation, getNavigationStateFromHistory, getPlaceCoordinates, getTabSelection, getTripSubviewNavigationSelection, normalizeNavigationState, shouldShowMobileContextBar, shouldShowMobileMoreTripShortcuts, shouldShowSearchBar } from './appNavigation';
import { getClosestMobileSheetMode, getMobileSheetPosition, getMobileSheetSnapPoints } from './mobileSheet';
import { flushPendingMapCameraAction, runOrQueueMapCameraAction, shouldRenderMapPane } from './mapPanePresentation';
import MapPaneErrorBoundary from './MapPaneErrorBoundary';
import { DISPLAY_MODES, getFreeSplitPanePosition, getResponsiveDisplayMode, getSaveStatusPresentation, getSidebarFooterVariant, getSplitSaveStatusPlacement, getSplitViewGridRows, getSplitViewScrollContainer, getViewportSize } from './splitView';
import { BRAND_NAME_EN, BRAND_NAME_KO } from './brand';
import AccountMoreActions from './AccountMoreActions';
import PlaceBusinessDetails from './PlaceBusinessDetails.jsx';
import { getGooglePlaceID } from './placeBusinessDetails.js';
import ItineraryRowMenu from './ItineraryRowMenu.jsx';
import TripRequiredEmptyState from './TripRequiredEmptyState';
import TripHomeActions from './TripHomeActions';
import { tripDayCount, groupTripsByStatus, isCollaborativeCopy, removeShareMetadata, tripDisplayTitle } from './tripWorkflow.js';
import AiItineraryImportDialog from './AiItineraryImportDialog';
import { getJournalEntries, getTravelDetails } from './travelMemory';
import { calculateSettlement, createExpensePayerSelection, getNextExpensePayerIndex, normalizeExpenseParticipants, normalizeSettlementParticipants } from './expenseSettlement';
import { createCashWallet, getCashWalletCreationCurrency, removeCashWalletState } from './cashWallets';
import { buildItineraryRouteGroups, getRoutePoint, normalizeRouteSettings, ROUTE_SETTINGS_STORAGE_KEY } from './itineraryRoutes';
import { findSavedPlace, getSavedPlaceEntries, getSavedPlacePresentation, toggleSavedPlace } from './savedPlacePresentation.js';
import SavedPlaceRow from './SavedPlaceRow.jsx';
import ItineraryEditDialog from './ItineraryEditDialog.jsx';
import ItineraryPlaceName from './ItineraryPlaceName.jsx';
import { getItineraryDisplayName, getItineraryNameLookupID, getItineraryPlaceLabel } from './itineraryPlaceName.js';
import useMapPlaceCoordinates from './useMapPlaceCoordinates';
import useItineraryRoadRoutes from './useItineraryRoadRoutes';
import ItineraryRouteSettings from './MapRouteSettings';
import { createNearbyOrderPreview, applyNearbyOrderPreview, sortDayItems, applyEditedDayItems, moveDayItem, isRouteOrderFixed } from './itineraryOrder';
import { getLodgings, lodgingForDate, tripDayDate } from './lodging';
import { ITINERARY_ICON_OPTIONS, getItineraryItemCategory, withItineraryIcon } from './itineraryCategories';
import { createSyncV2Repository } from './sync/syncV2Repository.js';
import { IndexedDBQueueStore } from './sync/indexedDBQueueStore.js';
import {
  LOCAL_SYNC_BACKUP_PREFIX, LEGACY_SAVED_PLACES_KEY,
  LEGACY_TRIPS_KEY, SYNC_MIGRATION_COMPLETED_PREFIX, SYNC_CHECKPOINT_PREFIX, comparableSyncPayload,
  createSyncCheckpoint, excludeSyncRows, getDefaultChecklist, planStartupSync, prepareLegacyMigrationSources, withSyncDisplayDefaults
} from './sync/localSyncStorage.js';
import { convertLegacyUserStateRows, hashLegacySnapshot } from './sync/legacyUserStateImporter.js';
import { planCollectionChanges, syncRecordsUnchanged } from './sync/collectionChanges.js';
import SyncMigrationDialog from './components/SyncMigrationDialog.jsx';
import { EXPENSE_CATEGORIES, EXPENSE_PAYMENT_LABELS, summarizeTripExpenses, createBudgetRateSnapshot, expenseCategory, getBudgetExpenseRate, getBudgetLimit, getExpenseDay, getExpenseKRW, getExpenseQuote as getEffectiveExchangeRate, getPreparationLabel, resolveExpenseConversion } from './expenseOverview.js';
import ExpenseDialog from './ExpenseDialog.jsx';
import './index.css';

// --- CONFIGURATION ---
const TeamBoard = lazy(() => import('./TeamBoard.jsx'));
const LazyMapPane = lazy(() => import('./MapPane.jsx'));
const LazySavedPlacesMapLoader = lazy(() => import('./MapPane.jsx').then(module => ({ default: module.SavedPlacesMapLoader })));
const LazyTravelMemoryPanel = lazy(() => import('./TravelMemoryPanel.jsx'));
const LazyTripManagementPanel = lazy(() => import('./TripManagementPanel.jsx'));
const LazyExpenseComparison = lazy(() => import('./ExpenseComparison.jsx'));
const LazyNearbyOrderPreview = lazy(() => import('./NearbyOrderPreview.jsx'));

const readStoredJson = (key, fallback) => {
  try {
    const saved = localStorage.getItem(key);
    return saved ? JSON.parse(saved) : fallback;
  } catch (error) {
    console.warn("저장된 데이터를 읽지 못했습니다.", error);
    return fallback;
  }
};

const writeStoredJson = (key, value) => {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch (error) {
    console.warn("저장 공간에 데이터를 기록하지 못했습니다.", error);
    return false;
  }
};

const getTimestamp = () => Date.now();

const dataUrlToBlob = (dataUrl) => {
  const [header, encoded] = dataUrl.split(',');
  const mimeMatch = header.match(/data:(.*?);base64/);
  const binary = atob(encoded);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return new Blob([bytes], { type: mimeMatch?.[1] || 'image/png' });
};

const saveBlobWithNativeBridge = (blob, fileName) => {
  const iosBridge = window.webkit?.messageHandlers?.travelPlanerDownload;
  const androidBridge = window.TravelPlanerAndroid;
  if (!iosBridge && !androidBridge?.postMessage) return false;

  const reader = new FileReader();
  reader.onloadend = () => {
    const payload = { fileName, dataUrl: String(reader.result || '') };
    if (iosBridge) iosBridge.postMessage(payload);
    else androidBridge.postMessage(JSON.stringify({ type: 'saveBase64File', ...payload }));
  };
  reader.readAsDataURL(blob);
  return true;
};

const saveBlobAsFile = (blob, fileName) => {
  if (saveBlobWithNativeBridge(blob, fileName)) return;
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
};

const isNativeShell = () => Boolean(
  window.webkit?.messageHandlers?.travelPlanerAuth || window.TravelPlanerAndroid?.postMessage
);

const openNativeAuthSession = (url) => {
  const iosBridge = window.webkit?.messageHandlers?.travelPlanerAuth;
  if (iosBridge) {
    iosBridge.postMessage(url);
    return true;
  }
  if (window.TravelPlanerAndroid?.postMessage) {
    window.TravelPlanerAndroid.postMessage(JSON.stringify({ type: 'openAuth', url }));
    return true;
  }
  return false;
};

const ONBOARDING_STORAGE_KEY = 'travelplaner_onboarding_seen_v1';
const SYNC_CONFLICT_DISMISSED_STORAGE_PREFIX = 'travelplaner_sync_conflict_dismissed_v1';
const ACCOUNT_DELETE_PENDING_STORAGE_KEY = 'travelplaner_account_delete_pending_v1';

const escapeIcsText = (value) => String(value || '')
  .replace(/\\/g, '\\\\')
  .replace(/;/g, '\\;')
  .replace(/,/g, '\\,')
  .replace(/\r?\n/g, '\\n');

const getIcsDateTime = (startDate, dayNumber, time, offsetMinutes = 0) => {
  const date = new Date(`${startDate}T${time || '09:00'}:00`);
  date.setDate(date.getDate() + (Number(dayNumber) - 1));
  date.setMinutes(date.getMinutes() + offsetMinutes);
  const pad = (number) => String(number).padStart(2, '0');
  return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}T${pad(date.getHours())}${pad(date.getMinutes())}00`;
};

const getCurrentTimeInputValue = () => {
  const now = new Date();
  return `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`;
};

const formatLocalDate = (date) => {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
};

const getEndDateForDayCount = (startDate, dayCount) => {
  if (!startDate || !Number.isFinite(dayCount) || dayCount < 1) return startDate;
  const endDate = new Date(`${startDate}T00:00:00`);
  if (Number.isNaN(endDate.getTime())) return startDate;
  endDate.setDate(endDate.getDate() + dayCount - 1);
  return formatLocalDate(endDate);
};

const buildItineraryForDayCount = (existingItinerary, dayCount) => (
  Array.from({ length: dayCount }, (_, index) => {
    const existingDay = (existingItinerary || [])[index];
    return existingDay
      ? { ...existingDay, day: index + 1 }
      : { day: index + 1, items: [] };
  })
);

const getFormattableText = (value) => {
  if (typeof value === 'string') return value;
  return value?.text || '';
};

const getAddressComponentText = (component) => (
  getFormattableText(component?.longText)
  || getFormattableText(component?.long_name)
  || getFormattableText(component?.shortText)
  || getFormattableText(component?.short_name)
  || ''
);

const normalizeRegionLabel = (value) => String(value || '')
  .replace(/^\d{4,6}\s+/u, '')
  .trim();

const getPlaceAddressGrouping = (components) => {
  if (!Array.isArray(components)) return { country: '', region: '' };

  const findComponent = (types) => components.find(component => (
    Array.isArray(component?.types) && types.some(type => component.types.includes(type))
  ));

  const country = getAddressComponentText(findComponent(['country']));
  const region = normalizeRegionLabel(getAddressComponentText(findComponent([
    'locality',
    'postal_town',
    'administrative_area_level_2',
    'administrative_area_level_1'
  ])));

  return { country, region };
};

const LLM_IMPORT_TEMPLATE = JSON.stringify({
  name: '나트랑 4박 5일 여행',
  country: '베트남',
  startDate: '2026-09-01',
  endDate: '2026-09-05',
  itinerary: [
    {
      day: 1,
      items: [
        {
          name: '깜라인 국제공항 도착',
          displayName: '공항 도착',
          time: '22:00',
          loc: 'Cam Ranh International Airport'
        }
      ]
    },
    {
      day: 2,
      items: [
        {
          name: '포나가르 참탑',
          displayName: '포나가르 참탑 방문',
          time: '10:00',
          loc: 'Po Nagar Cham Towers'
        },
        {
          name: '나트랑 야시장',
          displayName: '저녁 야시장',
          time: '19:00',
          loc: 'Nha Trang Night Market'
        }
      ]
    }
  ],
  reserveItems: [
    {
      name: '아이리조트 온천',
      displayName: '시간이 되면 방문할 장소',
      time: '15:00',
      loc: 'I-Resort Nha Trang'
    }
  ]
}, null, 2);

const parseImportedJsonText = (text) => {
  const trimmed = String(text || '').trim();
  const fencedJson = trimmed.match(/^```(?:json)?\s*([\s\S]*?)\s*```$/i);
  return JSON.parse(fencedJson ? fencedJson[1] : trimmed);
};

const countryToCurrency = {
  "가나": "GHS",
  "가봉": "XAF",
  "가이아나": "GYD",
  "감비아": "GMD",
  "과테말라": "GTQ",
  "그레나다": "XCD",
  "그리스": "EUR",
  "기니": "GNF",
  "기니비사우": "XOF",
  "나미비아": "NAD",
  "나우루": "AUD",
  "나이지리아": "NGN",
  "남아프리카공화국": "ZAR",
  "남수단": "SSP",
  "네덜란드": "EUR",
  "네팔": "NPR",
  "노르웨이": "NOK",
  "뉴질랜드": "NZD",
  "니제르": "XOF",
  "니카라과": "NIO",
  "대한민국": "KRW",
  "덴마크": "DKK",
  "도미니카": "XCD",
  "도미니카공화국": "DOP",
  "독일": "EUR",
  "동티모르": "USD",
  "라오스": "LAK",
  "라트비아": "EUR",
  "러시아": "RUB",
  "레바논": "LBP",
  "레소토": "LSL",
  "루마니아": "RON",
  "룩셈부르크": "EUR",
  "르완다": "RWF",
  "리비아": "LYD",
  "라이베리아": "LRD",
  "리투아니아": "EUR",
  "리히텐슈타인": "CHF",
  "마다가스카르": "MGA",
  "마셜 제도": "USD",
  "마카오": "MOP",
  "말라위": "MWK",
  "말레이시아": "MYR",
  "말리": "XOF",
  "멕시코": "MXN",
  "모나코": "EUR",
  "모로코": "MAD",
  "모리셔스": "MUR",
  "모리타니": "MRU",
  "모잠비크": "MZN",
  "몬테네그로": "EUR",
  "몰도바": "MDL",
  "몰디브": "MVR",
  "몰타": "EUR",
  "몽골": "MNT",
  "미국": "USD",
  "미얀마": "MMK",
  "미크로네시아": "USD",
  "바누아투": "VUV",
  "바레인": "BHD",
  "바베이도스": "BBD",
  "바티칸 시국": "EUR",
  "바하마": "BSD",
  "방글라데시": "BDT",
  "베냉": "XOF",
  "베네수엘라": "VES",
  "베트남": "VND",
  "벨기에": "EUR",
  "벨라루스": "BYN",
  "벨리즈": "BZD",
  "보스니아 헤르체고비나": "BAM",
  "보츠와나": "BWP",
  "볼리비아": "BOB",
  "부룬디": "BIF",
  "부르키나파소": "XOF",
  "부탄": "BTN",
  "북마케도니아": "MKD",
  "북한": "KPW",
  "불가리아": "BGN",
  "브라질": "BRL",
  "브루나이": "BND",
  "사모아": "WST",
  "산마리노": "EUR",
  "사우디아라비아": "SAR",
  "상투메 프린시페": "STN",
  "세네갈": "XOF",
  "세르비아": "RSD",
  "세이셸": "SCR",
  "세인트루시아": "XCD",
  "세인트빈센트 그레나딘": "XCD",
  "세인트키츠 네비스": "XCD",
  "소말리아": "SOS",
  "솔로몬 제도": "SBD",
  "수단": "SDG",
  "수리남": "SRD",
  "스리랑카": "LKR",
  "스웨덴": "SEK",
  "스위스": "CHF",
  "스페인": "EUR",
  "슬로바키아": "EUR",
  "슬로베니아": "EUR",
  "시리아": "SYP",
  "시에라리온": "SLE",
  "싱가포르": "SGD",
  "아랍에미리트": "AED",
  "아르메니아": "AMD",
  "아르헨티나": "ARS",
  "아이슬란드": "ISK",
  "아이티": "HTG",
  "아일랜드": "EUR",
  "아제르바이잔": "AZN",
  "아프가니스탄": "AFN",
  "안도라": "EUR",
  "앤티가 바부다": "XCD",
  "알바니아": "ALL",
  "알제리": "DZD",
  "앙골라": "AOA",
  "에콰도르": "USD",
  "에리트레아": "ERN",
  "에스토니아": "EUR",
  "에스와티니": "SZL",
  "에티오피아": "ETB",
  "엘살바도르": "USD",
  "영국": "GBP",
  "예멘": "YER",
  "오만": "OMR",
  "오스트리아": "EUR",
  "온두라스": "HNL",
  "요르단": "JOD",
  "우간다": "UGX",
  "우루과이": "UYU",
  "우즈베키스탄": "UZS",
  "우크라이나": "UAH",
  "이라크": "IQD",
  "이란": "IRR",
  "이스라엘": "ILS",
  "이집트": "EGP",
  "이탈리아": "EUR",
  "인도": "INR",
  "인도네시아": "IDR",
  "일본": "JPY",
  "자메이카": "JMD",
  "잠비아": "ZMW",
  "적도 기니": "XAF",
  "조지아": "GEL",
  "중국": "CNY",
  "중앙아프리카공화국": "XAF",
  "지부티": "DJF",
  "짐바브웨": "ZWG",
  "차드": "XAF",
  "칠레": "CLP",
  "카메룬": "XAF",
  "카보베르데": "CVE",
  "카자흐스탄": "KZT",
  "카타르": "QAR",
  "캄보디아": "KHR",
  "캐나다": "CAD",
  "케냐": "KES",
  "코모로": "KMF",
  "코트디부아르": "XOF",
  "코스타리카": "CRC",
  "코소보": "EUR",
  "콜롬비아": "COP",
  "콩고 공화국": "XAF",
  "콩고 민주공화국": "CDF",
  "쿠바": "CUP",
  "쿠웨이트": "KWD",
  "크로아티아": "EUR",
  "키르기스스탄": "KGS",
  "키리바시": "AUD",
  "키프로스": "EUR",
  "타지키스탄": "TJS",
  "탄자니아": "TZS",
  "태국": "THB",
  "터키": "TRY",
  "토고": "XOF",
  "통가": "TOP",
  "투르크메니스탄": "TMT",
  "투발루": "AUD",
  "튀니지": "TND",
  "트리니다드 토바고": "TTD",
  "파나마": "PAB",
  "파라과이": "PYG",
  "파키스탄": "PKR",
  "파푸아뉴기니": "PGK",
  "팔라우": "USD",
  "팔레스타인": "ILS",
  "페루": "PEN",
  "포르투갈": "EUR",
  "폴란드": "PLN",
  "프랑스": "EUR",
  "피지": "FJD",
  "핀란드": "EUR",
  "필리핀": "PHP",
  "헝가리": "HUF",
  "호주": "AUD",
  "홍콩": "HKD",
  "괌/사이판": "USD",
  "대만": "TWD"
};

const SUPPORTED_CURRENCY_CODES = Array.from(new Set(Object.values(countryToCurrency)));
const COUNTRY_OPTIONS = [
  '대한민국',
  ...Object.keys(countryToCurrency)
    .filter((country) => country !== '대한민국')
    .sort((a, b) => a.localeCompare(b, 'ko'))
];

const PAYMENT_METHODS = [
  { value: 'cash', label: '현금' },
  { value: 'card', label: '카드' },
  { value: 'transfer', label: '계좌이체' }
];

const getExpenseCategoryLabel = category => expenseCategory(category).label;
const getExpenseCategoryEmoji = category => expenseCategory(category).emoji;
const formatExpenseKRW = amount => amount === null ? '환율 확인 필요' : `₩${amount.toLocaleString('ko-KR')}`;

const getCashWalletsFromSettings = (budgetSettings = {}) => {
  const normalizeActual = value => value === '' || value === null || value === undefined ? '' : Number(value) || 0;
  if (Array.isArray(budgetSettings.cashWallets)) {
    return budgetSettings.cashWallets.map((wallet, index) => ({
      id: wallet.id || `${wallet.currency || 'KRW'}-${index}`,
      name: wallet.name || `${wallet.currency || 'KRW'} 현금`,
      currency: wallet.currency || budgetSettings.travelCurrency || 'USD',
      initial: Number(wallet.initial) || 0,
      additional: Number(wallet.additional) || 0,
      actualRemaining: normalizeActual(wallet.actualRemaining)
    }));
  }

  return Object.entries(budgetSettings.cashLedgers || {}).map(([currency, ledger]) => ({
    id: currency,
    name: ledger?.name || `${currency} 현금`,
    currency,
    initial: Number(ledger?.initial) || 0,
    additional: Number(ledger?.additional) || 0,
    actualRemaining: normalizeActual(ledger?.actualRemaining)
  }));
};

const getSafeExternalUrl = (value) => {
  try {
    const url = new URL(value);
    return ['http:', 'https:'].includes(url.protocol) ? url.href : '';
  } catch {
    return '';
  }
};

const copySyncValue = (value) => JSON.parse(JSON.stringify(value));

// Never treat a corrupt snapshot as an empty list during a save.
const loadScopedTrips = (key, fallback = []) => {
  const raw = localStorage.getItem(key);
  const saved = raw === null ? fallback : JSON.parse(raw);
  if (!Array.isArray(saved)) throw new Error('기기에 저장된 여행 목록을 확인해 주세요.');
  return saved.filter(trip => !trip.localOnly).map(withSyncDisplayDefaults);
};

async function teamRequest(action, input) {
  if (action === 'delete') {
    const { data, error } = await supabase.rpc('tripplot_private_recovery_ready', {});
    if (error || data !== true) throw new Error('동행자 기록 보호 기능을 확인할 수 없어 삭제를 중단했습니다.');
  }
  const { data, error } = await supabase.rpc('tripplot_team', { p_action: action, p_input: input });
  if (error?.code === 'PGRST202') {
    throw Object.assign(new Error('공동 여행을 준비 중입니다. 기존 공유 링크는 계속 사용할 수 있습니다.'), { code: error.code });
  }
  if (error || !data) throw new Error('공동 여행 연결을 확인하세요. 미전송 변경은 기기에 보관됩니다.');
  return data;
}

const requestSharedTripApi = async ({
  method = 'GET',
  id = '',
  tripData,
  accessToken = '',
  managementToken = '',
  expectedUpdatedAt
}) => {
  const url = new URL('/api/shared-trips', window.location.origin);
  if (id) url.searchParams.set('id', id);

  const headers = {};
  if (tripData !== undefined) headers['content-type'] = 'application/json';
  if (accessToken) headers.authorization = `Bearer ${accessToken}`;
  if (managementToken) headers['x-travelplaner-management-token'] = managementToken;

  const response = await fetch(url, {
    method,
    headers,
    body: tripData === undefined ? undefined : JSON.stringify({
      trip_data: tripData,
      expected_updated_at: expectedUpdatedAt
    }),
    credentials: 'same-origin'
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw Object.assign(new Error(payload?.error?.message || '공유 일정 요청에 실패했습니다.'), { status: response.status });
  }
  if (method === 'DELETE') {
    if (!payload?.deleted || payload.id !== id) throw new Error('공유 해제 응답을 확인하지 못했습니다.');
    return payload;
  }
  if (typeof payload?.trip?.id !== 'string' || !payload.trip.id ||
      (id && payload.trip.id.toLowerCase() !== id.toLowerCase()) || !isSharedSchedule(payload.trip.trip_data)) {
    throw Object.assign(new Error('공유 일정 응답을 확인하지 못했습니다.'), { status: 502 });
  }
  return {
    ...payload.trip,
    trip_data: publicSchedule(payload.trip.trip_data),
    management_token: payload.management_token || ''
  };
};

const getPaymentMethodLabel = (method) => (
  PAYMENT_METHODS.find(option => option.value === method)?.label || '결제수단 미지정'
);

const getCurrencySymbol = (code = 'KRW') => {
  try {
    return new Intl.NumberFormat('en-US', {
      style: 'currency',
      currency: code,
      currencyDisplay: 'narrowSymbol'
    }).formatToParts(0).find(part => part.type === 'currency')?.value || code;
  } catch {
    return code;
  }
};

const PremiumTimeInput = ({ value, onChange, label }) => {
  // Ensure we always have a valid time format even if value is empty
  const timeValue = value && value.includes(':') ? value : '09:00';
  const [hh, mm] = timeValue.split(':');
  
  const adjustTime = (type, amount) => {
    let [h, m] = timeValue.split(':').map(Number);
    if (type === 'h') {
      h = (h + amount + 24) % 24;
    } else {
      // Calculate using total minutes to handle hour overflow/underflow
      let totalMinutes = h * 60 + m + amount;
      totalMinutes = (totalMinutes + 1440) % 1440; // Handle 24h wrap around
      h = Math.floor(totalMinutes / 60);
      m = totalMinutes % 60;
    }
    
    const newH = h.toString().padStart(2, '0');
    const newM = m.toString().padStart(2, '0');
    onChange(`${newH}:${newM}`);
  };

  const setNow = () => {
    const now = new Date();
    const h = now.getHours().toString().padStart(2, '0');
    const m = now.getMinutes().toString().padStart(2, '0');
    onChange(`${h}:${m}`);
  };

  return (
    <div style={{ width: '100%', marginBottom: window.innerWidth < 768 ? '8px' : '20px' }}>
      {label && <div style={{ fontSize: '9px', fontWeight: '900', color: '#9ca3af', textTransform: 'uppercase', marginBottom: window.innerWidth < 768 ? '4px' : '8px', letterSpacing: '0.05em' }}>{label}</div>}
    <div style={{
        display: 'flex', 
        alignItems: 'center', 
        justifyContent: 'space-between',
        backgroundColor: 'white',
        padding: window.innerWidth < 768 ? '8px 12px' : '14px',
        borderRadius: '16px',
        boxShadow: '0 4px 20px rgba(0,0,0,0.04)',
        border: '1px solid #f1f5f9'
      }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '1px' }}>
            <button onClick={() => adjustTime('h', 1)} style={{ border: 'none', background: 'none', color: '#cbd5e1', cursor: 'pointer', padding: '1px' }}><ChevronUp size={12} /></button>
            <div style={{ fontSize: window.innerWidth < 768 ? '20px' : '26px', fontWeight: '900', color: '#0f172a', width: '30px', textAlign: 'center', fontVariantNumeric: 'tabular-nums', letterSpacing: '-0.02em' }}>{hh}</div>
            <button onClick={() => adjustTime('h', -1)} style={{ border: 'none', background: 'none', color: '#cbd5e1', cursor: 'pointer', padding: '1px' }}><ChevronDown size={12} /></button>
          </div>
          
          <div style={{ fontSize: '16px', fontWeight: '900', color: '#e2e8f0' }}>:</div>
          
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '1px' }}>
            <button onClick={() => adjustTime('m', 5)} style={{ border: 'none', background: 'none', color: '#cbd5e1', cursor: 'pointer', padding: '1px' }}><ChevronUp size={12} /></button>
            <div style={{ fontSize: window.innerWidth < 768 ? '20px' : '26px', fontWeight: '900', color: '#0f172a', width: '30px', textAlign: 'center', fontVariantNumeric: 'tabular-nums', letterSpacing: '-0.02em' }}>{mm}</div>
            <button onClick={() => adjustTime('m', -5)} style={{ border: 'none', background: 'none', color: '#cbd5e1', cursor: 'pointer', padding: '1px' }}><ChevronDown size={12} /></button>
          </div>
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <button 
            onClick={setNow}
            style={{ 
              padding: '2px 8px', 
              backgroundColor: '#f8fafc', 
              color: '#64748b', 
              border: '1px solid #e2e8f0', 
              borderRadius: '6px', 
              fontSize: '8px', 
              fontWeight: '900', 
              cursor: 'pointer'
            }}
          >
            현재 시간
          </button>
          <div style={{ display: 'flex', gap: '2px' }}>
            <button onClick={() => adjustTime('m', -30)} style={{ width: '28px', height: '24px', backgroundColor: '#f1f5f9', border: 'none', borderRadius: '4px', fontSize: '8px', fontWeight: '900', color: '#94a3b8', cursor: 'pointer' }}>-30</button>
            <button onClick={() => adjustTime('m', 30)} style={{ width: '28px', height: '24px', backgroundColor: '#eff6ff', border: 'none', borderRadius: '4px', fontSize: '8px', fontWeight: '900', color: '#3b82f6', cursor: 'pointer' }}>+30</button>
          </div>
        </div>
      </div>
    </div>
  );
};

const TIME_PERIOD_OPTIONS = ['AM', 'PM'];

export const ScrollTimeInput = ({ value, onChange, label, compact = false, variant = 'default', inline = false }) => {
  const timeValue = value && value.includes(':') ? value : '09:00';
  const [rawHour, rawMinute] = timeValue.split(':').map(Number);
  const hour24 = Number.isFinite(rawHour) ? Math.min(Math.max(rawHour, 0), 23) : 9;
  const minute = Number.isFinite(rawMinute) ? Math.min(Math.max(rawMinute, 0), 59) : 0;
  const period = hour24 >= 12 ? 'PM' : 'AM';
  const hour12 = hour24 % 12 || 12;
  const [isOpen, setIsOpen] = useState(false);
  const pickerRef = useRef(null);
  const periodRef = useRef(null);
  const hourRef = useRef(null);
  const minuteRef = useRef(null);
  const ITEM_HEIGHT = 40;
  const hours = Array.from({ length: 12 }, (_, index) => index + 1);
  const minutes = Array.from({ length: 60 }, (_, index) => index);

  useEffect(() => {
    if (!isOpen) return undefined;
    const handleOutsidePointer = (event) => {
      if (!pickerRef.current?.contains(event.target)) setIsOpen(false);
    };
    document.addEventListener('pointerdown', handleOutsidePointer);
    return () => document.removeEventListener('pointerdown', handleOutsidePointer);
  }, [isOpen]);

  const scrollToValue = (ref, index, behavior = 'auto') => {
    if (!ref.current) return;
    ref.current.scrollTo({ top: index * ITEM_HEIGHT, behavior });
  };

  useEffect(() => {
    if (!isOpen) return;
    scrollToValue(periodRef, TIME_PERIOD_OPTIONS.indexOf(period));
    scrollToValue(hourRef, hour12 - 1);
    scrollToValue(minuteRef, minute);
  }, [isOpen, period, hour12, minute]);

  const emitTime = (nextPeriod, nextHour12, nextMinute) => {
    const normalizedHour = nextHour12 % 12 + (nextPeriod === 'PM' ? 12 : 0);
    const nextValue = `${String(normalizedHour).padStart(2, '0')}:${String(nextMinute).padStart(2, '0')}`;
    if (nextValue !== timeValue) onChange(nextValue);
  };

  const handleScroll = (type, event) => {
    const index = Math.round(event.currentTarget.scrollTop / ITEM_HEIGHT);
    if (type === 'period') {
      emitTime(TIME_PERIOD_OPTIONS[Math.min(Math.max(index, 0), TIME_PERIOD_OPTIONS.length - 1)], hour12, minute);
    } else if (type === 'hour') {
      emitTime(period, Math.min(Math.max(index + 1, 1), 12), minute);
    } else {
      emitTime(period, hour12, Math.min(Math.max(index, 0), 59));
    }
  };

  const setNow = () => {
    const now = new Date();
    onChange(`${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`);
  };

  const adjustMinutes = (amount) => {
    const totalMinutes = (hour24 * 60 + minute + amount + 1440) % 1440;
    onChange(`${String(Math.floor(totalMinutes / 60)).padStart(2, '0')}:${String(totalMinutes % 60).padStart(2, '0')}`);
  };

  const renderScrollColumn = (items, selectedValue, ref, type, formatItem = (item) => String(item).padStart(2, '0')) => (
    <div className="expense-time-picker-column" style={{ flex: type === 'period' ? '1.2 1 0' : '1 1 0', minWidth: 0 }}>
      <div
        className="expense-time-picker-wheel"
        ref={ref}
        onScroll={(event) => handleScroll(type, event)}
        role="listbox"
        aria-label={type === 'period' ? '오전 또는 오후 선택' : type === 'hour' ? '시간 선택' : '분 선택'}
        style={{ height: '132px', overflowY: 'auto', overscrollBehavior: 'contain', scrollSnapType: 'y mandatory', scrollbarWidth: 'none', borderRadius: '14px', backgroundColor: '#f8fafc', WebkitOverflowScrolling: 'touch' }}
      >
        <div style={{ padding: `${ITEM_HEIGHT}px 0` }}>
          {items.map(item => (
            <button
              key={`${type}-${item}`}
              type="button"
              role="option"
              aria-selected={item === selectedValue}
              onClick={() => {
                if (type === 'period') emitTime(item, hour12, minute);
                if (type === 'hour') emitTime(period, item, minute);
                if (type === 'minute') emitTime(period, hour12, item);
              }}
              style={{ display: 'block', width: '100%', height: `${ITEM_HEIGHT}px`, padding: 0, border: 'none', backgroundColor: item === selectedValue ? 'var(--time-picker-accent)' : 'transparent', color: item === selectedValue ? 'white' : '#64748b', fontSize: item === selectedValue ? '18px' : '15px', fontWeight: item === selectedValue ? '900' : '700', fontVariantNumeric: 'tabular-nums', scrollSnapAlign: 'center', cursor: 'pointer' }}
            >
              {formatItem(item)}
            </button>
          ))}
        </div>
      </div>
    </div>
  );

  return (
    <div className={`expense-time-picker${variant === 'expense' ? ' expense-time-picker--expense' : ''}`} ref={pickerRef} style={{ position: 'relative', width: '100%', minWidth: 0, marginBottom: compact ? 0 : (window.innerWidth < 768 ? '8px' : '20px') }}>
      {label && <div className="expense-form-label" style={{ marginBottom: compact ? '6px' : '8px' }}>{label}</div>}
      <button
        type="button"
        className="expense-time-picker-trigger"
        onClick={() => setIsOpen(open => !open)}
        aria-label={`${label || '시간'} ${period === 'AM' ? '오전' : '오후'} ${String(hour12).padStart(2, '0')}:${String(minute).padStart(2, '0')}`}
        aria-expanded={isOpen}
        aria-haspopup="dialog"
        style={{ display: 'flex', alignItems: 'center', gap: '8px', width: '100%', minHeight: compact ? '42px' : '50px', padding: compact ? '10px 12px' : '12px 14px', border: `1px solid ${isOpen ? 'var(--time-picker-active-border)' : '#e2e8f0'}`, borderRadius: '12px', backgroundColor: 'white', color: '#1f2937', fontFamily: 'inherit', fontSize: compact ? '12px' : '14px', fontWeight: '800', cursor: 'pointer', textAlign: 'left', boxShadow: isOpen ? 'var(--time-picker-active-ring)' : 'none' }}
      >
        <Clock size={compact ? 14 : 17} color="#64748b" aria-hidden="true" />
        <span style={{ flex: 1 }}>{period === 'AM' ? '오전' : '오후'} {String(hour12).padStart(2, '0')}:{String(minute).padStart(2, '0')}</span>
        <ChevronDown size={16} color="#64748b" aria-hidden="true" />
      </button>

      {isOpen && (
        <div className="expense-time-picker-popover" role="dialog" aria-label={inline ? "일정 시간 선택" : "소비 시간 선택"} style={{ ...(inline ? { marginTop: '8px' } : { position: 'absolute', top: 'calc(100% + 8px)', left: 0, zIndex: 60 }), width: '100%', maxWidth: '100%', boxSizing: 'border-box', padding: '8px', border: '1px solid var(--time-picker-popover-border)', borderRadius: '18px', backgroundColor: 'white', boxShadow: 'var(--time-picker-popover-shadow)' }}>
          <div className="expense-time-picker-wheels" style={{ display: 'flex', alignItems: 'center', gap: '4px', minWidth: 0, padding: '4px', borderRadius: '15px', backgroundColor: 'var(--time-picker-wheel-background)' }}>
            {renderScrollColumn(TIME_PERIOD_OPTIONS, period, periodRef, 'period', item => item === 'AM' ? '오전' : '오후')}
            <span style={{ color: '#94a3b8', fontSize: '18px', fontWeight: '900' }}>·</span>
            {renderScrollColumn(hours, hour12, hourRef, 'hour')}
            <span style={{ color: '#94a3b8', fontSize: '18px', fontWeight: '900' }}>:</span>
            {renderScrollColumn(minutes, minute, minuteRef, 'minute')}
          </div>
          <div className="expense-time-picker-actions" style={{ display: 'grid', gridTemplateColumns: 'minmax(0, 1.5fr) repeat(2, minmax(32px, 0.65fr)) minmax(0, 1fr)', gap: '4px', marginTop: '8px' }}>
            <button type="button" onClick={setNow} style={{ minWidth: 0, padding: '8px 4px', border: 'none', borderRadius: '9px', backgroundColor: '#f1f5f9', color: '#64748b', fontSize: '10px', fontWeight: '900', cursor: 'pointer', whiteSpace: 'nowrap' }}>현재 시간</button>
            <button type="button" onClick={() => adjustMinutes(-30)} style={{ minWidth: 0, padding: '8px 4px', border: 'none', borderRadius: '9px', backgroundColor: '#f1f5f9', color: '#64748b', fontSize: '10px', fontWeight: '900', cursor: 'pointer' }}>-30</button>
            <button type="button" onClick={() => adjustMinutes(30)} style={{ minWidth: 0, padding: '8px 4px', border: 'none', borderRadius: '9px', backgroundColor: 'var(--time-picker-accent-soft)', color: 'var(--time-picker-accent)', fontSize: '10px', fontWeight: '900', cursor: 'pointer' }}>+30</button>
            <button type="button" onClick={() => setIsOpen(false)} style={{ minWidth: 0, padding: '8px 4px', border: 'none', borderRadius: '9px', backgroundColor: 'var(--time-picker-accent)', color: 'white', fontSize: '10px', fontWeight: '900', cursor: 'pointer' }}>완료</button>
          </div>
        </div>
      )}
    </div>
  );
};

const ExpenseChoiceGroup = ({ options, value, onChange, ariaLabel, className = '', scrollable = false }) => (
  <div
    className={`expense-choice-group${scrollable ? ' is-scrollable' : ''}${className ? ` ${className}` : ''}`}
    role="group"
    aria-label={ariaLabel}
  >
    {options.map((option) => {
      const isSelected = String(value) === String(option.value);
      return (
        <button
          key={String(option.value)}
          type="button"
          className={`expense-choice-button${isSelected ? ' is-selected' : ''}${option.value ? ` is-${option.value}` : ''}`}
          aria-pressed={isSelected}
          title={option.title || option.label}
          onClick={() => onChange(option.value)}
        >
          {option.emoji && <span aria-hidden="true">{option.emoji}</span>}
          <span>{option.label}</span>
        </button>
      );
    })}
  </div>
);

export const ExpensePayerSelectMenu = ({
  id,
  labelId,
  ariaLabel,
  options,
  selectedId,
  activeIndex,
  onSelect,
  onActiveIndexChange,
  optionRefs,
  style
}) => (
  <div
    id={`${id}-listbox`}
    className="expense-payer-select-popover"
    role="listbox"
    aria-label={ariaLabel}
    aria-labelledby={labelId}
    style={style}
  >
    {options.map((person, index) => (
      <button
        key={`expense-payer-option-${person.id}`}
        id={`${id}-option-${index}`}
        ref={element => { optionRefs.current[index] = element; }}
        type="button"
        className={`expense-payer-select-option${person.id === selectedId ? ' is-selected' : ''}${index === activeIndex ? ' is-active' : ''}`}
        role="option"
        aria-selected={person.id === selectedId}
        tabIndex={-1}
        onMouseEnter={() => onActiveIndexChange(index)}
        onClick={() => onSelect(person.id)}
      >
        <span>{person.name}</span>
        {person.id === selectedId && <Check size={16} aria-hidden="true" />}
      </button>
    ))}
  </div>
);

export const ExpensePayerSelect = ({ id, labelId, ariaLabel, options, value, onChange, className = '' }) => {
  const [isOpen, setIsOpen] = useState(false);
  const [activeIndex, setActiveIndex] = useState(-1);
  const [menuPosition, setMenuPosition] = useState(null);
  const [menuPortal, setMenuPortal] = useState(null);
  const triggerRef = useRef(null);
  const menuRef = useRef(null);
  const optionRefs = useRef([]);
  const selectedIndex = Math.max(0, options.findIndex(person => person.id === value));
  const selectedPerson = options[selectedIndex];

  const updateMenuPosition = useCallback(() => {
    const trigger = triggerRef.current;
    if (!trigger || typeof window === 'undefined') return;
    const rect = trigger.getBoundingClientRect();
    setMenuPortal(trigger.closest('dialog') || document.body);
    const spaceBelow = Math.max(0, window.innerHeight - rect.bottom - 10);
    const spaceAbove = Math.max(0, rect.top - 10);
    const estimatedHeight = Math.min(320, (options.length * 44) + 16);
    const openAbove = spaceBelow < estimatedHeight && spaceAbove > spaceBelow;
    const availableHeight = openAbove ? spaceAbove : spaceBelow;
    const width = Math.min(rect.width, window.innerWidth - 16);
    const left = Math.max(8, Math.min(rect.left, window.innerWidth - width - 8));
    setMenuPosition({
      left,
      width,
      top: openAbove ? undefined : rect.bottom + 6,
      bottom: openAbove ? window.innerHeight - rect.top + 6 : undefined,
      maxHeight: Math.max(80, Math.min(320, availableHeight))
    });
  }, [options.length]);

  const openMenu = (initialIndex = selectedIndex) => {
    updateMenuPosition();
    setActiveIndex(initialIndex);
    setIsOpen(true);
  };

  const closeMenu = (restoreFocus = false) => {
    setIsOpen(false);
    setMenuPosition(null);
    if (restoreFocus) triggerRef.current?.focus();
  };

  const selectOption = (nextId) => {
    onChange(nextId);
    closeMenu(true);
  };

  useEffect(() => {
    if (!isOpen) return undefined;
    updateMenuPosition();
    const handleOutsidePointer = (event) => {
      if (!triggerRef.current?.contains(event.target) && !menuRef.current?.contains(event.target)) closeMenu();
    };
    const handleViewportChange = () => updateMenuPosition();
    document.addEventListener('pointerdown', handleOutsidePointer);
    window.addEventListener('resize', handleViewportChange);
    window.addEventListener('scroll', handleViewportChange, true);
    return () => {
      document.removeEventListener('pointerdown', handleOutsidePointer);
      window.removeEventListener('resize', handleViewportChange);
      window.removeEventListener('scroll', handleViewportChange, true);
    };
  }, [isOpen, updateMenuPosition]);

  useEffect(() => {
    if (!isOpen || activeIndex < 0) return;
    optionRefs.current[activeIndex]?.scrollIntoView?.({ block: 'nearest' });
  }, [activeIndex, isOpen]);

  const handleKeyDown = (event) => {
    if (event.key === 'Escape' && isOpen) {
      event.preventDefault();
      closeMenu(true);
      return;
    }
    if (event.key === 'Tab' && isOpen) {
      closeMenu();
      return;
    }
    if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
      event.preventDefault();
      if (!isOpen) {
        openMenu(getNextExpensePayerIndex(-1, event.key, options.length));
      } else {
        setActiveIndex(current => getNextExpensePayerIndex(current, event.key, options.length));
      }
      return;
    }
    if (event.key === 'Enter' || event.key === ' ' || event.key === 'Spacebar') {
      event.preventDefault();
      if (!isOpen) {
        openMenu();
      } else if (activeIndex >= 0 && options[activeIndex]) {
        selectOption(options[activeIndex].id);
      }
    }
  };

  return (
    <>
      <div className={`expense-payer-select${className ? ` ${className}` : ''}${isOpen ? ' is-open' : ''}`}>
        <button
          ref={triggerRef}
          id={id}
          type="button"
          className="expense-payer-select-trigger"
          role="combobox"
          aria-labelledby={`${labelId} ${id}-value`}
          aria-expanded={isOpen}
          aria-haspopup="listbox"
          aria-controls={`${id}-listbox`}
          aria-activedescendant={isOpen && activeIndex >= 0 ? `${id}-option-${activeIndex}` : undefined}
          onClick={() => (isOpen ? closeMenu() : openMenu())}
          onKeyDown={handleKeyDown}
        >
          <span id={`${id}-value`}>{selectedPerson?.name || '지출자 선택'}</span>
          <ChevronDown size={16} aria-hidden="true" />
        </button>
      </div>
      {isOpen && menuPosition && createPortal(
        <div ref={menuRef}>
          <ExpensePayerSelectMenu
            id={id}
            labelId={labelId}
            ariaLabel={ariaLabel}
            options={options}
            selectedId={selectedPerson?.id}
            activeIndex={activeIndex}
            onSelect={selectOption}
            onActiveIndexChange={setActiveIndex}
            optionRefs={optionRefs}
            style={menuPosition}
          />
        </div>,
        menuPortal || document.body
      )}
    </>
  );
};

export const ExpenseSplitFields = ({ participants, payerId, participantIds, participantIdsExplicit, onChange, compact = false }) => {
  const safeParticipants = normalizeSettlementParticipants(participants);
  const selectedIds = Array.isArray(participantIds) && participantIds.length > 0
    ? participantIds
    : ['self'];
  const safePayerId = safeParticipants.some(person => person.id === payerId) ? payerId : 'self';
  const selectPayer = (nextPayerId) => {
    onChange(createExpensePayerSelection(nextPayerId, selectedIds, participantIdsExplicit));
  };
  const toggleParticipant = (participantId) => {
    const nextIds = selectedIds.includes(participantId)
      ? selectedIds.filter(id => id !== participantId)
      : [...selectedIds, participantId];
    if (!nextIds.length) return;
    onChange({
      payerId: safePayerId,
      participantIds: nextIds,
      participantIdsExplicit: true
    });
  };

  return (
    <div className={`expense-split-fields${compact ? ' is-compact' : ''}`}>
      <div className="expense-split-payer-field">
        <label id={compact ? 'expense-edit-payer-label' : 'expense-payer-label'} className="expense-form-label" htmlFor={compact ? 'expense-edit-payer-select' : 'expense-payer-select'}>지출자</label>
        <ExpensePayerSelect
          id={compact ? 'expense-edit-payer-select' : 'expense-payer-select'}
          labelId={compact ? 'expense-edit-payer-label' : 'expense-payer-label'}
          ariaLabel="누가 결제했는지 선택"
          options={safeParticipants}
          value={safePayerId}
          onChange={selectPayer}
        />
      </div>
      <div className="expense-split-participants-field">
        <div className="expense-form-label">함께 사용한 사람 <span className="expense-split-count">{selectedIds.length}명</span></div>
        <div className="expense-split-participant-list" role="group" aria-label="함께 사용한 사람 선택">
          {safeParticipants.map(person => {
            const isSelected = selectedIds.includes(person.id);
            return (
              <button
                key={`expense-participant-${person.id}`}
                type="button"
                className={`expense-split-participant${isSelected ? ' is-selected' : ''}`}
                aria-pressed={isSelected}
                disabled={isSelected && selectedIds.length === 1}
                onClick={() => toggleParticipant(person.id)}
              >
                {person.name}
              </button>
            );
          })}
        </div>
        <p className="expense-split-hint">선택한 사람끼리 지출을 나눠요.</p>
      </div>
    </div>
  );
};

const ItineraryEmojiPicker = ({ value, onChange }) => (
  <div style={{ marginBottom: '12px' }}>
    <div style={{ fontSize: '9px', fontWeight: '900', color: '#64748b', marginBottom: '6px' }}>
      일정 아이콘
    </div>
    <div role="radiogroup" aria-label="일정 아이콘 선택" style={{ display: 'flex', flexWrap: 'wrap', gap: '6px' }}>
      {ITINERARY_ICON_OPTIONS.map(({ emoji, label }) => (
        <button
          key={emoji}
          type="button"
          role="radio"
          aria-label={`${emoji} 아이콘`}
          title={label}
          aria-checked={value === emoji}
          onClick={() => onChange(emoji)}
          style={{ width: '34px', height: '34px', display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 0, border: `1px solid ${value === emoji ? '#2563eb' : '#e2e8f0'}`, borderRadius: '10px', backgroundColor: value === emoji ? '#eff6ff' : 'white', boxShadow: value === emoji ? '0 0 0 2px rgba(37, 99, 235, 0.12)' : 'none', fontSize: '18px', cursor: 'pointer', transition: 'all 0.15s' }}
        >
          {emoji}
        </button>
      ))}
    </div>
    <p role="status" style={{ margin: '6px 0 0', color: '#64748b', fontSize: '10px', lineHeight: 1.5 }}>
      카테고리: <strong>{ITINERARY_ICON_OPTIONS.find(option => option.category === getItineraryItemCategory({ emoji: value }))?.label || '기타'}</strong> · 일정에 자동 저장됩니다.
      {getItineraryItemCategory({ emoji: value }) === 'meal' && ' 식사는 가까운 순 정렬에서 기존 시간에 고정됩니다.'}
    </p>
  </div>
);


const SOFT_KEYBOARD_VIEWPORT_DELTA = 120;

const isSoftKeyboardVisible = () => Boolean(
  window.visualViewport &&
  window.innerHeight - window.visualViewport.height > SOFT_KEYBOARD_VIEWPORT_DELTA
);

function TripChecklistItem({ item, readOnly, onToggle }) {
  // React restores controlled checkboxes at the end of the input event.
  // Keep immediate feedback while the write waits for another tab's lock.
  const [checked, showChecked] = React.useOptimistic(Boolean(item.checked));
  const change = event => {
    const value = event.target.checked;
    React.startTransition(async () => {
      showChecked(value);
      await onToggle(item.id, value);
    });
  };
  return (
    <label>
      <input type="checkbox" checked={checked} onChange={change} disabled={readOnly} />
      <span>{item.label}</span>
    </label>
  );
}

// Never render a device snapshot before the auth client resolves. A new owner
// gets a fresh component tree, including dialogs, editor drafts and undo state.
function App() {
  const [session, setSession] = useState(undefined);
  const [recovery, setRecovery] = useState(null);
  const [deletionNotice, setDeletionNotice] = useState(null);
  useEffect(() => {
    let active = true;
    let generation = 0;
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, next) => {
      if (!active) return;
      generation++;
      if (event === 'PASSWORD_RECOVERY') setRecovery(next?.user?.id);
      if (event === 'SIGNED_OUT') setRecovery(null);
      setSession(next);
    });
    // Also recheck a suspended tab when it returns from the back-forward
    // cache, or when storage changes in a browser without BroadcastChannel.
    const refresh = () => {
      const current = ++generation;
      void supabase.auth.getSession().then(({ data }) => {
        if (active && current === generation) setSession(data.session);
      }).catch(() => { if (active && current === generation) setSession(null); });
    };
    const storageChanged = event => {
      if (event.key === authStorageKey || event.key === null) refresh();
    };
    window.addEventListener('storage', storageChanged);
    window.addEventListener('pageshow', refresh);
    return () => {
      active = false;
      subscription.unsubscribe();
      window.removeEventListener('storage', storageChanged);
      window.removeEventListener('pageshow', refresh);
    };
  }, []);

  if (session === undefined) return <main role="status">저장된 여행을 확인하고 있습니다.</main>;
  return <TravelWorkspace key={session?.user?.id ?? 'guest'} session={session}
    recovery={Boolean(session && recovery === session.user.id)} onRecovered={setRecovery}
    deletionNotice={deletionNotice} onDeletionNotice={setDeletionNotice} onSession={setSession} />;
}

function TravelWorkspace({ session, recovery, onRecovered, deletionNotice, onDeletionNotice, onSession }) {
  const actorID = session?.user?.id ?? null;
  const { trips: tripsKey, places: placesKey, navigation: navigationKey, currencies: currenciesKey } = storageKeys(actorID);
  const readDeviceTrips = useCallback(fallback => loadScopedTrips(tripsKey, fallback), [tripsKey]);
  const parseDay = (day) => parseInt(String(day).replace(/[^0-9]/g, '')) || 0;

  // --- GLOBAL UI & AUTH STATE ---
  const restoreOwnerRef = useRef(actorID);
  const syncRepositoryRef = useRef(null);
  const syncRecordsRef = useRef(new Map());
  const syncReadyUserRef = useRef('');
  const syncBaselineRef = useRef(new Map());
  const syncCheckpointWriteRef = useRef(0);
  const syncWorkRef = useRef({ queue: Promise.resolve(), active: 0, version: 0, blocked: false, generation: { trip: 0, savedPlace: 0 }, dirty: { trip: false, savedPlace: false } });
  const [syncInitAttempt, setSyncInitAttempt] = useState(0);
  React.useLayoutEffect(() => {
    restoreOwnerRef.current = actorID;
    return () => {
      restoreOwnerRef.current = undefined;
      syncReadyUserRef.current = '';
    };
  }, [actorID]);
  const [showAuthModal, setShowAuthModal] = useState(false);
  const [authMode, setAuthMode] = useState('login');
  const [authEmail, setAuthEmail] = useState('');
  const [authPassword, setAuthPassword] = useState('');
  const [authPasswordConfirm, setAuthPasswordConfirm] = useState('');
  const [authError, setAuthError] = useState('');
  const [authMessage, setAuthMessage] = useState('');
  const [authSubmitting, setAuthSubmitting] = useState(false);
  const [showAuthPassword, setShowAuthPassword] = useState(false);
  const [showAccountDeleteModal, setShowAccountDeleteModal] = useState(false);
  const [accountDeleteConfirmation, setAccountDeleteConfirmation] = useState('');
  const [accountDeleteError, setAccountDeleteError] = useState('');
  const [isDeletingAccount, setIsDeletingAccount] = useState(false);
  
  const [windowSize, setWindowSize] = useState(() => getViewportSize({
    innerWidth: window.innerWidth,
    innerHeight: window.innerHeight,
    visualViewport: window.visualViewport
  }));
  const [isSoftKeyboardOpen, setIsSoftKeyboardOpen] = useState(isSoftKeyboardVisible);

  useEffect(() => {
    const handleResize = () => {
      setWindowSize(getViewportSize({
        innerWidth: window.innerWidth,
        innerHeight: window.innerHeight,
        visualViewport: window.visualViewport
      }));
      setIsSoftKeyboardOpen(isSoftKeyboardVisible());
    };
    window.addEventListener('resize', handleResize);
    window.visualViewport?.addEventListener('resize', handleResize);
    return () => {
      window.removeEventListener('resize', handleResize);
      window.visualViewport?.removeEventListener('resize', handleResize);
    };
  }, []);

  const [isCoarsePointer, setIsCoarsePointer] = useState(() => (
    window.matchMedia?.('(pointer: coarse)').matches ?? false
  ));

  useEffect(() => {
    if (!window.matchMedia) return undefined;

    const pointerQuery = window.matchMedia('(pointer: coarse)');
    const handlePointerChange = (event) => setIsCoarsePointer(event.matches);

    if (pointerQuery.addEventListener) {
      pointerQuery.addEventListener('change', handlePointerChange);
      return () => pointerQuery.removeEventListener('change', handlePointerChange);
    }

    pointerQuery.addListener(handlePointerChange);
    return () => pointerQuery.removeListener(handlePointerChange);
  }, []);

  const [sheetMode, setSheetMode] = useState('half'); // 'collapsed' | 'half' | 'full'
  const displayMode = getResponsiveDisplayMode({
    width: windowSize.width,
    height: windowSize.height,
    isCoarsePointer
  });
  const isSplitView = displayMode === DISPLAY_MODES.SPLIT;
  const isBottomNavigationViewport = isSplitView || windowSize.width < 768;
  const bottomNavigationItems = getBottomNavigationItems();
  const sidebarFooterVariant = getSidebarFooterVariant(displayMode);
  const splitSaveStatusPlacement = getSplitSaveStatusPlacement(displayMode);
  const [splitPanePosition, setSplitPanePosition] = useState(null);
  const sidebarOpen = isSplitView || sheetMode !== 'collapsed';
  const setSidebarOpen = (open) => {
    setSheetMode(open ? 'half' : 'collapsed');
  };
  // Keep the expanded mobile sheet below the fixed search field.
  const mobileSheetTop = Math.min(112, Math.max(0, windowSize.height - 60));

  const [isDragging, setIsDragging] = useState(false);
  const [dragOffset, setDragOffset] = useState(0);
  const [dragStartY, setDragStartY] = useState(0);
  const mobileSheetPosition = getMobileSheetPosition({
    height: windowSize.height,
    mode: sheetMode,
    dragOffset
  });
  const splitViewScrollContainer = getSplitViewScrollContainer(displayMode);
  const splitPanePositionForRender = isSplitView
    ? getFreeSplitPanePosition({
      height: windowSize.height,
      position: splitPanePosition,
      dragOffset
    })
    : null;

  useEffect(() => {
    const animationFrame = window.requestAnimationFrame(() => {
      if (!isSplitView) {
        setSplitPanePosition(null);
        setDragOffset(0);
        return;
      }

      setSplitPanePosition((currentPosition) => getFreeSplitPanePosition({
        height: windowSize.height,
        position: currentPosition ?? windowSize.height * 0.5
      }));
    });

    return () => window.cancelAnimationFrame(animationFrame);
  }, [isSplitView, windowSize.height]);

  const onPointerDown = (e) => {
    const target = e.target;
    if (
      target.closest('.drag-handle') ||
      (!isSplitView && target.closest('.sidebar-header') && !target.closest('button') && !target.closest('a') && !target.closest('input'))
    ) {
      e.currentTarget.setPointerCapture?.(e.pointerId);
      setIsDragging(true);
      setDragStartY(e.clientY);
    }
  };

  const onPointerMove = (e) => {
    if (!isDragging) return;
    const diff = e.clientY - dragStartY;
    setDragOffset(diff);
  };

  const onPointerEnd = (e) => {
    if (!isDragging) return;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture?.(e.pointerId);
    }
    setIsDragging(false);
    
    if (isSplitView) {
      setSplitPanePosition(splitPanePositionForRender);
    } else if (windowSize.width < 768) {
      const H = windowSize.height;
      const snapPoints = getMobileSheetSnapPoints(H);
      const finalTranslatePx = getMobileSheetPosition({ height: H, mode: sheetMode, dragOffset });
      setSheetMode(getClosestMobileSheetMode(finalTranslatePx, snapPoints));
    } else {
      if (sidebarOpen) {
        if (dragOffset > 100) setSidebarOpen(false);
      } else {
        if (dragOffset < -100) setSidebarOpen(true);
      }
    }
    setDragOffset(0);
  };
  const [initialNavigationState] = useState(() => {
    const defaultState = getDefaultNavigationState();
    return isNativeShell() ? readStoredJson(navigationKey, defaultState) : defaultState;
  });
  const [viewMode, setViewMode] = useState(() => initialNavigationState?.viewMode || 'trips');
  const [mobileRootTab, setMobileRootTab] = useState(() => initialNavigationState?.rootTab || 'trips');
  const [tabSnapshots, setTabSnapshots] = useState(() => (
    initialNavigationState?.tabSnapshots || getDefaultNavigationState().tabSnapshots
  ));
  const sidebarScrollRegionRef = useRef(null);
  const sidebarListContentRef = useRef(null);
  const sidebarScrollPositionsRef = useRef({});
  const navigationHistoryInitializedRef = useRef(false);
  const navigationHistoryKeyRef = useRef('');
  const skipNavigationHistoryPushRef = useRef(false);
  const [isMobileHeaderHidden, setIsMobileHeaderHidden] = useState(false);
  const updateTabSnapshot = (rootTab, updates) => {
    setTabSnapshots((current) => ({
      ...current,
      [rootTab]: { ...(current[rootTab] || {}), ...updates }
    }));
  };
  const openItinerary = (tripId = activeTripId) => {
    setIsMobileHeaderHidden(false);
    setMobileRootTab('trips');
    setViewMode('itinerary');
    if (tripId) setActiveTripId(tripId);
    updateTabSnapshot('trips', { viewMode: 'itinerary', activeTripId: tripId || null });
    if (windowSize.width < 768) setSheetMode('half');
  };
  const openTravelMemory = (tripId = activeTripId) => {
    const selection = getTripSubviewNavigationSelection({
      viewMode: 'memory',
      activeTripId: tripId,
      isBottomNavigationViewport
    });
    if (!selection) return;
    setIsMobileHeaderHidden(false);
    setMobileRootTab(selection.rootTab);
    setViewMode(selection.viewMode);
    if (tripId) setActiveTripId(tripId);
    updateTabSnapshot(selection.rootTab, { viewMode: selection.viewMode, activeTripId: selection.activeTripId });
    if (windowSize.width < 768) setSheetMode('full');
  };
  const openTripManagement = () => {
    setIsMobileHeaderHidden(false);
    setMobileRootTab('more');
    setViewMode('more');
    updateTabSnapshot('more', { viewMode: 'more', activeTripId });
    setShowTripManagement(true);
    if (windowSize.width < 768) setSheetMode('full');
  };
  const openMemoryPlace = (place) => {
    if (!getRoutePoint(place) && !getGooglePlaceID(place)) return;

    const mapPlace = {
      ...place,
      name: place.name || '일정 장소',
      displayName: place.name || '일정 장소',
      loc: place.address || '',
      emoji: place.emoji || '📍'
    };
    setSelectedPlace(mapPlace);
    const mobileSelection = getMemoryPlaceNavigationSelection(isBottomNavigationViewport);
    if (mobileSelection) {
      setMobileRootTab(mobileSelection.rootTab);
      setViewMode(mobileSelection.viewMode);
      updateTabSnapshot(mobileSelection.rootTab, { viewMode: mobileSelection.viewMode, activeTripId });
      setSidebarOpen(mobileSelection.showSidebar);
      if (windowSize.width < 768) setSheetMode('full');
    }
    setPendingFocusPlace(mapPlace);
  };
  const openFavorites = () => {
    setIsMobileHeaderHidden(false);
    setMobileRootTab('favorites');
    setViewMode('favorites');
    updateTabSnapshot('favorites', { viewMode: 'favorites', activeTripId });
    setSheetMode(currentMode => getMobileViewModeSheetMode({
      viewMode: 'favorites',
      viewportWidth: windowSize.width,
      currentMode
    }));
  };

  const handleBottomNavigationSelect = (key) => {
    if (key === 'trips' && readOnlySharedTrip) {
      return leaveSharedPreview();
    }
    const selection = getTabSelection({
      currentRootTab: mobileRootTab,
      key,
      tabSnapshots,
      activeTripId
    });
    setIsMobileHeaderHidden(false);
    setMobileRootTab(selection.rootTab);
    setViewMode(selection.viewMode);
    if (selection.activeTripId !== activeTripId) setActiveTripId(selection.activeTripId);
    updateTabSnapshot(selection.rootTab, { viewMode: selection.viewMode, activeTripId: selection.activeTripId });
    setSidebarOpen(true);
    if (windowSize.width < 768) setSheetMode('full');
  };

  const handleSidebarScroll = (e) => {
    sidebarScrollPositionsRef.current[`${mobileRootTab}:${viewMode}`] = e.currentTarget.scrollTop;
    if (isSplitView || windowSize.width >= 768) return;
    const shouldHideHeader = e.currentTarget.scrollTop > 8;
    setIsMobileHeaderHidden((hidden) => hidden === shouldHideHeader ? hidden : shouldHideHeader);
  };

  useEffect(() => {
    const scrollTarget = isSplitView ? sidebarScrollRegionRef.current : sidebarListContentRef.current;
    if (!scrollTarget) return undefined;

    const frame = window.requestAnimationFrame(() => {
      scrollTarget.scrollTop = sidebarScrollPositionsRef.current[`${mobileRootTab}:${viewMode}`] || 0;
    });
    return () => window.cancelAnimationFrame(frame);
  }, [isSplitView, mobileRootTab, viewMode]);

  const mobileRootPresentation = getMobileRootPresentation({ rootTab: mobileRootTab, viewMode });
  const showSearchBar = shouldShowSearchBar({
    isBottomNavigationViewport,
    mapVisible: mobileRootPresentation.mapVisible
  });

  const [searchQuery, setSearchQuery] = useState('');
  const [searchInput, setSearchInput] = useState('');
  const [searchResult, setSearchResult] = useState(null);
  const [activeDay, setActiveDay] = useState(null);
  const [itineraryFilter, setItineraryFilter] = useState(null);
  const [pinPlacementEnabled, setPinPlacementEnabled] = useState(false);
  const [savedScheduleDraft, setSavedScheduleDraft] = useState(null);
  const [itineraryEmoji, setItineraryEmoji] = useState('📍');
  const [expandedCountries, setExpandedCountries] = useState({});
  const [expandedRegions, setExpandedRegions] = useState({});
  const [editingTripId, setEditingTripId] = useState(null);
  const [editTripData, setEditTripData] = useState({ name: "", startDate: "", endDate: "", country: "" });
  const [showEditTripModal, setShowEditTripModal] = useState(false);
  const [editTripError, setEditTripError] = useState('');
  const [showCreateTripModal, setShowCreateTripModal] = useState(false);
  const [createTripData, setCreateTripData] = useState({ name: "", startDate: "", endDate: "", country: "" });
  const [createTripError, setCreateTripError] = useState('');
  const [openItineraryAfterCreate, setOpenItineraryAfterCreate] = useState(false);
  const [confirmDeleteId, setConfirmDeleteId] = useState(null);
  const [copiedId, setCopiedId] = useState(null);
  const [map, setMap] = useState(null);
  const [pendingFocusPlace, setPendingFocusPlace] = useState(null);
  const mapRef = useRef(null);
  const pendingMapCameraActionRef = useRef(null);
  const [selectedPlace, setSelectedPlace] = useState(null);
  const [isLoadingDB, setIsLoadingDB] = useState(true);
  const [syncStatus, setSyncStatus] = useState('saved');
  const [showShareToast, setShowShareToast] = useState(false);
  const [hasTriggeredToast, setHasTriggeredToast] = useState(false);
  const [teamSource, setTeamSource] = useState(null);
  const [sharePrompt, setSharePrompt] = useState(null);
  const [showJoinTripModal, setShowJoinTripModal] = useState(false);
  const [joinTripCode, setJoinTripCode] = useState('');
  const [joinTripError, setJoinTripError] = useState('');
  const [isJoiningTrip, setIsJoiningTrip] = useState(false);
  const [itineraryTime, setItineraryTime] = useState('');
  const [itineraryDisplayName, setItineraryDisplayName] = useState('');
  const [editingTimeItem, setEditingTimeItem] = useState(null);
  const [showCustomModal, setShowCustomModal] = useState(false);
  const feedbackRef = useRef(null);
  useEffect(() => {
    const dialog = feedbackRef.current;
    if (!showCustomModal || !dialog) return;
    dialog.showModal();
    return () => dialog.close();
  }, [showCustomModal]);
  const [modalConfig, setModalConfig] = useState({ type: 'success', title: '', message: '' });
  const [showPasteModal, setShowPasteModal] = useState(false);
  const [pasteText, setPasteText] = useState('');
  const [showFullRoute, setShowFullRoute] = useState(false);
  const [mapRouteSettings, setMapRouteSettings] = useState(() => normalizeRouteSettings(readStoredJson(ROUTE_SETTINGS_STORAGE_KEY, null)));
  const handleMapRouteSettingsChange = useCallback(nextSettings => {
    const normalized = normalizeRouteSettings(nextSettings);
    setMapRouteSettings(normalized);
    writeStoredJson(ROUTE_SETTINGS_STORAGE_KEY, normalized);
  }, []);
  const [userLocation, setUserLocation] = useState(null);
  const [showOnboarding, setShowOnboarding] = useState(() => !readStoredJson(ONBOARDING_STORAGE_KEY, false));
  const [onboardingStep, setOnboardingStep] = useState(0);
  const [mergeNotice, setMergeNotice] = useState(null);
  const [syncConflictNotice, setSyncConflictNotice] = useState(null);
  const [syncMigration, setSyncMigration] = useState(null);
  const [isSyncMigrationBusy, setIsSyncMigrationBusy] = useState(false);
  const [notificationPermission, setNotificationPermission] = useState(() => (
    typeof Notification === 'undefined' ? 'unsupported' : Notification.permission
  ));
  const [budgetPanel, setBudgetPanel] = useState(null);
  const [settlementParticipantName, setSettlementParticipantName] = useState('');
  const [showChecklist, setShowChecklist] = useState(false);
  const [showTripManagement, setShowTripManagement] = useState(false);
  const [showExpenseComparison, setShowExpenseComparison] = useState(false);
  const [checklistDraft, setChecklistDraft] = useState('');
  const [cashWalletId, setCashWalletId] = useState(null);
  const [deferredInstallPrompt, setDeferredInstallPrompt] = useState(null);
  const [isBulkMoveMode, setIsBulkMoveMode] = useState(false);
  const [selectedItineraryItems, setSelectedItineraryItems] = useState([]);
  const [bulkMoveTargetDay, setBulkMoveTargetDay] = useState(1);
  const [undoStack, setUndoStack] = useState([]);
  const [nearbyOrderPreview, setNearbyOrderPreview] = useState(null);
  const [readOnlySharedTrip, setReadOnlySharedTrip] = useState(null);
  const [sharedViewError, setSharedViewError] = useState('');
  const [isOnline, setIsOnline] = useState(() => typeof navigator === 'undefined' ? true : navigator.onLine);
  const { label: standardSaveLabel, color: standardSaveColor } = getSaveStatusPresentation({
    isOnline,
    isLoadingDB,
    syncStatus
  });

  const dismissSyncConflictNotice = () => {
    const signature = syncConflictNotice?.signature;
    if (signature && session?.user?.id) {
      writeStoredJson(`${SYNC_CONFLICT_DISMISSED_STORAGE_PREFIX}_${session.user.id}`, signature);
    }
    setSyncConflictNotice(null);
  };

  const getSyncV2Repository = useCallback(() => {
    if (!syncRepositoryRef.current) {
      syncRepositoryRef.current = createSyncV2Repository({
        supabase,
        queueStore: new IndexedDBQueueStore(),
        comparablePayload: comparableSyncPayload
      });
    }
    return syncRepositoryRef.current;
  }, []);

  const handleMyLocation = () => {
    if (!navigator.geolocation) {
      setModalConfig({ 
        type: 'error', 
        title: '위치 정보 지원 불가', 
        message: '이 브라우저에서는 위치 정보를 사용할 수 없습니다.' 
      });
      setShowCustomModal(true);
      return;
    }

    navigator.geolocation.getCurrentPosition(
      (position) => {
        const { latitude, longitude } = position.coords;
        const newPos = { lat: latitude, lng: longitude };
        setUserLocation(newPos);
        runOrQueueMapCameraAction(mapRef, pendingMapCameraActionRef, (activeMap) => {
          activeMap.panTo(newPos);
          activeMap.setZoom(15);
        });
      },
      (error) => {
        console.error("Geolocation error:", error);
        setModalConfig({ 
          type: 'error', 
          title: '위치 정보 오류', 
          message: '위치 정보를 가져올 수 없습니다. GPS 권한을 허용했는지 확인해주세요.' 
        });
        setShowCustomModal(true);
      },
      { enableHighAccuracy: true }
    );
  };

  const dayColors = [
    '#4f46e5', // Indigo
    '#10b981', // Emerald
    '#f59e0b', // Amber
    '#ef4444', // Red
    '#8b5cf6', // Violet
    '#ec4899', // Pink
    '#06b6d4', // Cyan
    '#f97316'  // Orange
  ];

  // --- DATA STATE ---
  const [favorites, setFavorites] = useState(() => {
    const savedFavorites = readStoredJson(placesKey, []);
    return Array.isArray(savedFavorites) ? savedFavorites : [];
  });

  const [favoriteCurrencies, setFavoriteCurrencies] = useState(() => {
    const savedCurrencies = readStoredJson(currenciesKey, null);
    if (!Array.isArray(savedCurrencies)) return ['USD'];
    return Array.from(new Set(savedCurrencies.filter(code => SUPPORTED_CURRENCY_CODES.includes(code))));
  });

  const [trips, setTrips] = useState(() => {
    const savedTrips = readStoredJson(tripsKey, null);
    if (Array.isArray(savedTrips)) {
      // Remove local-only test trips when the app starts. Real trips are kept intact.
      const cleanedTrips = savedTrips.filter(trip => !trip.localOnly);
      if (cleanedTrips.length !== savedTrips.length) {
        writeStoredJson(tripsKey, cleanedTrips);
      }
      return cleanedTrips.map(withSyncDisplayDefaults);
    }
    
    if (actorID || !allowLegacyGuestStorage(localStorage)) return [];
    const oldItinerary = readStoredJson("world_pro_v16", []);
    const oldBudget = readStoredJson("world_pro_budget_v1", { limitKRW: 1000000, travelCurrency: "USD" });
    const oldExpenses = readStoredJson("world_pro_expenses_v1", []);
    
    if (oldItinerary.length > 0 || oldExpenses.length > 0) {
      const migratedTrip = {
        id: Date.now().toString(),
        name: "첫 여행",
        itinerary: oldItinerary.length > 0 ? oldItinerary : [{ day: 1, items: [] }],
        reserveItems: [],
        budgetSettings: oldBudget,
        expenses: oldExpenses,
        settlementParticipants: [{ id: 'self', name: '나' }],
        checklist: getDefaultChecklist(),
        travelDetails: getTravelDetails({}),
        journalEntries: [],
        createdAt: Date.now(),
        updatedAt: Date.now()
      };
      writeStoredJson(tripsKey, [migratedTrip]);
      return [migratedTrip];
    }
    return [];
  });

  const tripListToday = formatLocalDate(new Date());
  const tripGroups = useMemo(() => groupTripsByStatus(trips || [], tripListToday), [trips, tripListToday]);

  const [activeTripId, setActiveTripId] = useState(() => initialNavigationState?.activeTripId || null);

  const [exchangeRates, setExchangeRates] = useState({});
  const [exchangeRateInfo, setExchangeRateInfo] = useState({ date: '', source: '자동 환율' });
  const [expenseInput, setExpenseInput] = useState(() => ({ desc: '', amount: '', currency: '', paymentMethod: 'card', category: 'other', memo: '', day: 1, time: getCurrentTimeInputValue(), payerId: 'self', participantIds: ['self'] }));
  const [editingExpenseId, setEditingExpenseId] = useState(null);
  const [expenseEditInput, setExpenseEditInput] = useState(null);
  const [addingExpense, setAddingExpense] = useState(false);
  const [expenseAction, setExpenseAction] = useState(null);
  const [confirmExpenseRemoval, setConfirmExpenseRemoval] = useState(false);
  const [compactExpenses, setCompactExpenses] = useState(true);
  const [placeSuggestions, setPlaceSuggestions] = useState([]);

  // A remote refresh must not silently move the starting point of an open editor.
  const sharedWork = JSON.stringify(trips.filter(t => t.sharedId)
    .map(t => [t.sharedId, t.sharedDraft?.version]));
  const pendingShares = trips.filter(t => t.sharedDraft && t.sharedDraft.actor === (session?.user?.id ?? null));
  const sharedDecision = pendingShares.some(({ sharedDraft }) => sharedDraft.conflict || sharedDraft.blocked);
  const showShareStatus = isOnline && pendingShares.length > 0 && syncStatus !== 'error';
  const saveStatusLabel = showShareStatus ? (sharedDecision ? '공유 확인 필요' : '기기에 저장됨') : standardSaveLabel;
  const saveStatusColor = showShareStatus && sharedDecision ? '#a64909' : standardSaveColor;
  const promptTrip = sharePrompt && sharePrompt.actor === (session?.user?.id ?? null)
    ? trips.find(trip => trip.id === sharePrompt.id && (trip.sharedId ?? null) === (sharePrompt.revokeId ?? null)) : null;
  const holdRefresh = Boolean(showEditTripModal || editingTimeItem || isBulkMoveMode || promptTrip);
  const suggestionRequestRef = useRef(0);
  const autocompleteSessionTokenRef = useRef(null);
  const makeEntityId = () => crypto.randomUUID();

  const getAuthRedirectUrl = () => (
    typeof window !== 'undefined'
      ? (isNativeShell() ? 'travelplaner://auth/callback' : `${window.location.origin}${window.location.pathname}`)
      : undefined
  );

  const clearAccountDeletionIntent = () => {
    sessionStorage.removeItem(ACCOUNT_DELETE_PENDING_STORAGE_KEY);
    const currentUrl = new URL(window.location.href);
    currentUrl.searchParams.delete('account');
    window.history.replaceState({}, '', `${currentUrl.pathname}${currentUrl.search}${currentUrl.hash}`);
  };

  const resetAuthForm = () => {
    setAuthEmail('');
    setAuthPassword('');
    setAuthPasswordConfirm('');
    setAuthError('');
    setAuthMessage('');
    setShowAuthPassword(false);
  };

  const openAuthModal = (mode = 'login') => {
    resetAuthForm();
    setAuthMode(mode);
    setShowAuthModal(true);
  };

  const closeAuthModal = () => {
    if (authSubmitting) return;
    if (sessionStorage.getItem(ACCOUNT_DELETE_PENDING_STORAGE_KEY)) clearAccountDeletionIntent();
    setShowAuthModal(false);
    resetAuthForm();
  };

  const requestAccountDeletion = () => {
    if (!session) sessionStorage.setItem(ACCOUNT_DELETE_PENDING_STORAGE_KEY, 'true');
    setAccountDeleteConfirmation('');
    setAccountDeleteError('');
    if (session) {
      setShowAccountDeleteModal(true);
    } else {
      openAuthModal('login');
    }
  };

  const closeAccountDeleteModal = () => {
    if (isDeletingAccount) return;
    clearAccountDeletionIntent();
    setShowAccountDeleteModal(false);
    setAccountDeleteConfirmation('');
    setAccountDeleteError('');
  };

  const stillSignedIn = () => readStoredJson(authStorageKey, null)?.user?.id === actorID;
  const signOut = async () => {
    if (!actorID || !stillSignedIn()) return;
    try {
      const { error } = await supabase.auth.signOut({ scope: 'local' });
      if (error) throw error;
    } catch {
      // A failed remote revocation must not leave an active local session.
      // Only clear this session, never a different account in a newer tab.
      const current = readStoredJson(authStorageKey, null);
      if (current && current.user?.id !== actorID) return;
      localStorage.removeItem(authStorageKey);
      onSession(null);
    }
  };

  const handleDeleteAccount = async (event) => {
    event.preventDefault();
    if (accountDeleteConfirmation !== '삭제' || isDeletingAccount) return;

    setIsDeletingAccount(true);
    setAccountDeleteError('');
    try {
      const { data: { session: currentSession } } = await supabase.auth.getSession();
      if (!currentSession?.access_token || currentSession.user?.id !== actorID) throw new Error('로그인 세션이 만료되었습니다. 다시 로그인해주세요.');

      const response = await fetch('/api/account', {
        method: 'DELETE',
        headers: {
          authorization: `Bearer ${currentSession.access_token}`,
          'content-type': 'application/json'
        },
        credentials: 'same-origin'
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || !payload.deleted) {
        throw new Error(payload?.error?.message || '계정을 삭제하지 못했습니다.');
      }

      if (stillSignedIn()) clearAccountDeletionIntent();
      setShowAccountDeleteModal(false);
      setAccountDeleteConfirmation('');
      restoreOwnerRef.current = undefined;
      syncReadyUserRef.current = '';
      const cleanup = await Promise.allSettled([
        Promise.resolve().then(() => clearAccountStorage(localStorage, actorID)),
        Promise.resolve().then(() => getSyncV2Repository().removeAccountQueue(actorID)),
        removeAccountMedia(actorID)
      ]);
      if (!stillSignedIn()) return;
      const incomplete = cleanup.some(result => result.status === 'rejected');
      onDeletionNotice(incomplete
        ? '계정은 삭제했지만 이 기기의 일부 파일을 지우지 못했습니다. 비로그인 여행을 백업한 뒤 사이트 데이터를 확인해 주세요.'
        : '계정과 동기화 데이터를 삭제했습니다. 비로그인 상태에서 만든 원본 여행은 그대로 유지됩니다.');
      await signOut();
    } catch (error) {
      setAccountDeleteError(error.message || '계정을 삭제하지 못했습니다. 잠시 후 다시 시도해주세요.');
    } finally {
      setIsDeletingAccount(false);
    }
  };

  const handleGoogleLogin = async () => {
    setAuthError('');
    const nativeShell = isNativeShell();
    const { data, error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      options: {
        redirectTo: getAuthRedirectUrl(),
        skipBrowserRedirect: nativeShell
      }
    });
    if (error) {
      setAuthError(error.message || 'Google 로그인에 실패했습니다.');
      return;
    }
    if (nativeShell && data?.url && !openNativeAuthSession(data.url)) {
      setAuthError('네이티브 로그인 창을 열지 못했습니다.');
    }
  };

  const handleEmailAuthSubmit = async (event) => {
    event.preventDefault();
    const email = authEmail.trim();
    setAuthError('');
    setAuthMessage('');

    if (authMode !== 'new-password' && (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) {
      setAuthError('올바른 이메일 주소를 입력해주세요.');
      return;
    }

    if (authMode === 'reset') {
      setAuthSubmitting(true);
      const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo: getAuthRedirectUrl() });
      setAuthSubmitting(false);
      if (error) {
        setAuthError(error.message || '비밀번호 재설정 메일을 보내지 못했습니다.');
        return;
      }
      setAuthMessage('비밀번호 재설정 링크를 이메일로 보냈습니다. 메일의 링크를 눌러 새 비밀번호를 설정해주세요.');
      return;
    }

    if (authPassword.length < 6) {
      setAuthError('비밀번호는 6자 이상 입력해주세요.');
      return;
    }

    if (authMode === 'signup' || authMode === 'new-password') {
      if (authPassword !== authPasswordConfirm) {
        setAuthError('비밀번호가 서로 일치하지 않습니다.');
        return;
      }
    }

    setAuthSubmitting(true);
    if (authMode === 'new-password') {
      const { error } = await supabase.auth.updateUser({ password: authPassword });
      setAuthSubmitting(false);
      if (error) {
        setAuthError(error.message || '비밀번호를 변경하지 못했습니다.');
        return;
      }
      setAuthMessage('비밀번호가 변경되었습니다.');
      window.setTimeout(() => closeAuthModal(), 900);
      return;
    }

    if (authMode === 'signup') {
      const { data, error } = await supabase.auth.signUp({
        email,
        password: authPassword,
        options: { emailRedirectTo: getAuthRedirectUrl() }
      });
      setAuthSubmitting(false);
      if (error) {
        setAuthError(error.message || '회원가입에 실패했습니다.');
        return;
      }
      if (data.session) {
        setShowAuthModal(false);
        resetAuthForm();
      } else {
        setAuthMessage('회원가입이 완료되었습니다. 이메일 인증 링크를 확인한 뒤 로그인해주세요.');
      }
      return;
    }

    const { error } = await supabase.auth.signInWithPassword({ email, password: authPassword });
    setAuthSubmitting(false);
    if (error) {
      setAuthError('이메일 또는 비밀번호를 확인해주세요.');
      return;
    }
    setShowAuthModal(false);
    resetAuthForm();
  };

  // --- EFFECTS ---

  useEffect(() => {
    const handleOnline = () => {
      setIsOnline(true);
      setSyncStatus(previous => previous === 'offline' ? 'saved' : previous);
    };
    const handleOffline = () => setIsOnline(false);
    const handleInstallPrompt = (event) => {
      event.preventDefault();
      setDeferredInstallPrompt(event);
    };
    window.addEventListener('online', handleOnline);
    window.addEventListener('offline', handleOffline);
    window.addEventListener('beforeinstallprompt', handleInstallPrompt);
    return () => {
      window.removeEventListener('online', handleOnline);
      window.removeEventListener('offline', handleOffline);
      window.removeEventListener('beforeinstallprompt', handleInstallPrompt);
    };
  }, []);

  const installPwa = async () => {
    if (!deferredInstallPrompt) return;
    deferredInstallPrompt.prompt();
    await deferredInstallPrompt.userChoice;
    setDeferredInstallPrompt(null);
  };

  // A shared URL opens a non-editable itinerary without requiring the viewer
  // to import it into their own account first.
  useEffect(() => {
    const sharedCode = new URLSearchParams(window.location.search).get('share');
    if (!sharedCode) return undefined;

    let cancelled = false;
    requestSharedTripApi({ id: sharedCode })
      .then((data) => {
        if (cancelled) return;
        setReadOnlySharedTrip({ ...data.trip_data, sharedId: data.id });
        setActiveTripId(`readonly-${data.id}`);
        setMobileRootTab('trips');
        setViewMode('itinerary');
        setShowOnboarding(false);
        setSyncStatus('saved');
      })
      .catch(() => {
        if (!cancelled) {
          setSharedViewError('공유 일정을 불러오지 못했습니다. 네트워크 상태를 확인해주세요.');
          setSyncStatus('error');
        }
      });

    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    if (readOnlySharedTrip) return;
    const currentState = {
      rootTab: mobileRootTab,
      viewMode,
      activeTripId,
      tabSnapshots
    };
    const normalizedState = normalizeNavigationState(
      currentState,
      (trips || []).map(trip => trip.id)
    );
    const currentKey = JSON.stringify(currentState);
    const normalizedKey = JSON.stringify(normalizedState);

    // Reconcile navigation with the trips available to the current session.
    if (normalizedState.rootTab !== mobileRootTab) setMobileRootTab(normalizedState.rootTab);
    if (normalizedState.viewMode !== viewMode) setViewMode(normalizedState.viewMode);
    if (normalizedState.activeTripId !== activeTripId) setActiveTripId(normalizedState.activeTripId);
    if (JSON.stringify(normalizedState.tabSnapshots) !== JSON.stringify(tabSnapshots)) {
      setTabSnapshots(normalizedState.tabSnapshots);
    }
    if (isNativeShell() && (currentKey !== normalizedKey || readStoredJson(navigationKey, null) === null)) {
      writeStoredJson(navigationKey, normalizedState);
    }
  }, [activeTripId, mobileRootTab, readOnlySharedTrip, tabSnapshots, trips, viewMode, navigationKey]);

  useEffect(() => {
    const currentState = {
      rootTab: mobileRootTab,
      viewMode,
      activeTripId,
      tabSnapshots
    };
    const historyState = createNavigationHistoryState(currentState);
    const historyKey = JSON.stringify(historyState);

    if (!navigationHistoryInitializedRef.current) {
      window.history.replaceState(historyState, '', window.location.href);
      navigationHistoryInitializedRef.current = true;
      navigationHistoryKeyRef.current = historyKey;
      return;
    }
    if (skipNavigationHistoryPushRef.current) {
      skipNavigationHistoryPushRef.current = false;
      navigationHistoryKeyRef.current = historyKey;
      return;
    }
    if (navigationHistoryKeyRef.current === historyKey) return;
    window.history.pushState(historyState, '', window.location.href);
    navigationHistoryKeyRef.current = historyKey;
  }, [activeTripId, mobileRootTab, tabSnapshots, viewMode]);

  useEffect(() => {
    const restoreNavigationFromHistory = (event) => {
      const availableTripIds = (trips || []).map(trip => trip.id);
      if (readOnlySharedTrip?.sharedId) availableTripIds.push(`readonly-${readOnlySharedTrip.sharedId}`);
      const nextState = getNavigationStateFromHistory(event.state, availableTripIds);
      if (!nextState) return;

      skipNavigationHistoryPushRef.current = true;
      setMobileRootTab(nextState.rootTab);
      setViewMode(nextState.viewMode);
      setActiveTripId(nextState.activeTripId);
      setTabSnapshots(nextState.tabSnapshots);
      setIsMobileHeaderHidden(false);
      if (window.innerWidth < 768) setSheetMode('full');
    };

    window.addEventListener('popstate', restoreNavigationFromHistory);
    return () => window.removeEventListener('popstate', restoreNavigationFromHistory);
  }, [readOnlySharedTrip, trips]);

  // Also clear a test trip that may still be held by an already-open local page.
  useEffect(() => {
    const cleanedTrips = (trips || []).filter(trip => !trip.localOnly);
    if (cleanedTrips.length === (trips || []).length) return;
    setTrips(cleanedTrips);
    writeStoredJson(tripsKey, cleanedTrips);
  }, [trips, tripsKey]);

  useEffect(() => {
    if (!recovery) return;
    setAuthMode('new-password');
    setAuthError('');
    setAuthMessage('새 비밀번호를 입력해주세요.');
    setShowAuthModal(true);
    onRecovered(null);
  }, [recovery, onRecovered]);

  useEffect(() => {
    if (!session && deletionNotice) {
      setModalConfig({ type: 'success', title: '계정 삭제 완료', message: deletionNotice });
      setShowCustomModal(true);
      onDeletionNotice(null);
    }
  }, [session, deletionNotice, onDeletionNotice]);

  useEffect(() => {
    if (new URLSearchParams(window.location.search).get('account') === 'delete') {
      sessionStorage.setItem(ACCOUNT_DELETE_PENDING_STORAGE_KEY, 'true');
    }
  }, []);

  useEffect(() => {
    if (!sessionStorage.getItem(ACCOUNT_DELETE_PENDING_STORAGE_KEY)) return;
    if (session) {
      // Consume this intent once in the tab that requested it.
      clearAccountDeletionIntent();
      setShowAuthModal(false);
      setShowAccountDeleteModal(true);
    } else if (!showAuthModal) {
      openAuthModal('login');
    }
  // Re-run only when the resolved authentication or modal state changes.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [session, showAuthModal]);

  // Reset activeDay when trip changes
  useEffect(() => {
    // Intentionally reset the selected day when switching trips.
    setActiveDay(null);
    setItineraryFilter(null);
    setPinPlacementEnabled(false);
    setShowChecklist(false);
    setChecklistDraft('');
    setShowExpenseComparison(false);
    // Do not carry a previous trip's payer or participants into a new trip.
    setExpenseInput(current => ({ ...current, desc: '', amount: '', memo: '', currency: '', paymentMethod: 'card', conversionMode: 'auto', manualAmountKRW: '', manualExchangeRate: '',
      category: 'other', preparationLabel: '', payerId: 'self', participantIds: ['self'], participantIdsExplicit: false }));
    setEditingExpenseId(null);
    setExpenseEditInput(null);
    setAddingExpense(false);
    setExpenseAction(null);
    setConfirmExpenseRemoval(false);
    setSettlementParticipantName('');
  }, [activeTripId]);

  // Reset the custom itinerary name when the selected place changes
  useEffect(() => {
    // Keep the custom label in sync with the selected place.
    setItineraryDisplayName(selectedPlace?.displayName || '');
    setItineraryEmoji(selectedPlace?.emoji || '📍');
  }, [selectedPlace]);

  const persistSyncCheckpoint = useCallback(async (userID) => {
    const write = ++syncCheckpointWriteRef.current;
    const baseline = syncBaselineRef.current;
    try {
      const checkpoint = await createSyncCheckpoint(userID, baseline);
      if (syncCheckpointWriteRef.current === write && syncBaselineRef.current === baseline && syncReadyUserRef.current === userID) {
        writeStoredJson(`${SYNC_CHECKPOINT_PREFIX}${userID}`, checkpoint);
      }
    } catch (error) {
      console.warn('동기화 기준을 저장하지 못했습니다.', error);
    }
  }, []);

  const hydrateSyncRecords = useCallback((userID, records, restoredLinks = []) => {
    if (restoreOwnerRef.current !== userID) return;
    const recordMap = new Map(records.map(record => [`${record.type}:${record.recordID}`, record]));
    syncRecordsRef.current = recordMap;
    const activeRecords = records.filter(record => !record.deletedAt && record.payload && typeof record.payload === 'object');
    const localTripsByID = new Map(
      (readStoredJson(tripsKey, []) || [])
        .filter(trip => trip?.id !== undefined && trip?.id !== null)
        .map(trip => [String(trip.id), trip])
    );
    for (const trip of restoredLinks) localTripsByID.set(String(trip.id), trip);
    const nextTrips = activeRecords
      .filter(record => record.type === 'trip' && !record.payload.localOnly)
      .map(record => withSyncDisplayDefaults(
        restoreLinkMetadata(record.payload, localTripsByID.get(String(record.recordID)), userID)
      ));
    const remoteTripIDs = new Set(nextTrips.map(trip => String(trip.id)));
    for (const trip of localTripsByID.values()) {
      if (trip?.localOnly && !remoteTripIDs.has(String(trip.id))) nextTrips.push(trip);
    }
    const nextFavorites = activeRecords
      .filter(record => record.type === 'savedPlace')
      .map(record => record.payload);

    const displayed = new Map([
      ...nextTrips.filter(trip => !trip.localOnly).map(trip => [`trip:${trip.id}`, copySyncValue(getPrivateCloudTrip(trip))]),
      ...nextFavorites.map(place => [`savedPlace:${place.id}`, copySyncValue(place)])
    ]);
    syncBaselineRef.current = new Map(records.map(record => {
      const key = `${record.type}:${record.recordID}`;
      return [key, { record, payload: displayed.get(key) ?? null }];
    }));
    syncWorkRef.current.dirty = { trip: false, savedPlace: false };
    syncWorkRef.current.blocked = false;

    setTrips(nextTrips);
    setFavorites(nextFavorites);
    const tripsSaved = writeStoredJson(tripsKey, nextTrips);
    const placesSaved = writeStoredJson(placesKey, nextFavorites);
    syncReadyUserRef.current = userID;
    setSyncStatus(tripsSaved && placesSaved ? 'saved' : 'error');
    if (tripsSaved && placesSaved) void persistSyncCheckpoint(userID);
  }, [persistSyncCheckpoint, tripsKey, placesKey]);

  // Cloud Sync Initialization: read legacy rows only; v1 is never written by this client.
  useEffect(() => {
    let cancelled = false;
    const userID = session?.user?.id;
    syncReadyUserRef.current = '';
    if (!userID) {
      syncRecordsRef.current = new Map();
      syncBaselineRef.current = new Map();
      setSyncMigration(null);
      setIsLoadingDB(false);
      setSyncStatus('saved');
      return () => { cancelled = true; };
    }

    setSyncConflictNotice(null);
    setSyncMigration(null);
    setSyncStatus('saving');
    setIsLoadingDB(true);
    const initialMutationVersion = syncWorkRef.current.version;

    const initCloudDB = async () => {
      try {
        await syncWorkRef.current.queue;
        if (cancelled) return;
        const repository = getSyncV2Repository();
        const pendingResults = await repository.resumePendingOperations(userID);
        const pendingConflicts = pendingResults.filter(({ result }) => result.status === 'conflict');
        const [{ data: legacyData, error: legacyError }, initialRemoteRecords] = await Promise.all([
          supabase.from('user_state').select('*').eq('user_id', userID),
          repository.listAllRecords(userID)
        ]);
        if (legacyError) throw legacyError;
        if (cancelled) return;

        const migrationMarker = readStoredJson(`${SYNC_MIGRATION_COMPLETED_PREFIX}${userID}`, null);
        const localTrips = readStoredJson(tripsKey, trips || []);
        const localFavorites = readStoredJson(placesKey, favorites || []);
        const restoredLinks = await verifiedLegacyLinks(localStorage, userID, initialRemoteRecords);
        const guest = await guestImportSource(localStorage, migrationMarker?.guestFingerprint);
        const guestRows = [
          { key: LEGACY_TRIPS_KEY, value: guest.trips.map(getPrivateCloudTrip) },
          { key: LEGACY_SAVED_PLACES_KEY, value: guest.places }
        ];
        const cachedRows = [
          { key: LEGACY_TRIPS_KEY, value: (Array.isArray(localTrips) ? localTrips : []).filter(trip => !trip?.localOnly).map(getPrivateCloudTrip) },
          { key: LEGACY_SAVED_PLACES_KEY, value: Array.isArray(localFavorites) ? localFavorites : [] }
        ];
        const legacyCloudRows = (legacyData || []).filter(row => [LEGACY_TRIPS_KEY, LEGACY_SAVED_PLACES_KEY].includes(row.key));
        const legacyDeviceSnapshotRows = allowLegacyGuestStorage(localStorage)
          ? [{ key: LEGACY_SAVED_PLACES_KEY, value: readStoredJson(LEGACY_SAVED_PLACES_KEY, []) }]
          : [];
        const legacyFingerprint = await hashLegacySnapshot([...legacyCloudRows, ...legacyDeviceSnapshotRows]);
        const keyOf = item => `${item.type}:${item.recordID}`;
        const remoteByKey = new Map(initialRemoteRecords.map(record => [keyOf(record), record]));
        const pendingKeys = new Set(pendingConflicts.map(({ operation }) => keyOf(operation)));
        const { localRows, legacyRows, completionMarker, recoveredCount } = await prepareLegacyMigrationSources({
          userID, cloudRows: legacyCloudRows, deviceRows: legacyDeviceSnapshotRows, localRows: cachedRows,
          remoteRecords: initialRemoteRecords, fingerprint: legacyFingerprint, marker: migrationMarker, pendingKeys
        });
        completionMarker.guestFingerprint = guest.fingerprint;
        const local = convertLegacyUserStateRows(userID, localRows, comparableSyncPayload);
        const duplicateKeys = new Set(local.duplicates.filter(item => !item.identical).map(keyOf));
        const startupCandidates = local.records.filter(item => !duplicateKeys.has(keyOf(item)) && !pendingKeys.has(keyOf(item)));
        const checkpoint = readStoredJson(`${SYNC_CHECKPOINT_PREFIX}${userID}`, null);
        const startup = await planStartupSync(userID, checkpoint, startupCandidates, initialRemoteRecords);
        const reviewKeys = new Set(startup.review.map(keyOf));
        const handledKeys = new Set(startupCandidates.filter(item => !reviewKeys.has(keyOf(item))).map(keyOf));
        for (const change of startup.changes) {
          if (cancelled) return;
          if (syncWorkRef.current.version !== initialMutationVersion) {
            setSyncInitAttempt(attempt => attempt + 1);
            return;
          }
          const operation = { ...change, userID, operationID: makeEntityId(), deletedAt: null };
          const result = await repository.applyOperation(operation);
          if (result.record) remoteByKey.set(keyOf(operation), result.record);
          if (result.status === 'conflict') {
            handledKeys.delete(keyOf(operation));
            pendingConflicts.push({ operation, result });
          }
        }
        if (cancelled) return;
        const remoteRecords = [...remoteByKey.values()];
        const importRows = [...legacyRows, ...excludeSyncRows(userID, localRows, handledKeys), ...guestRows];
        const preview = await repository.previewLegacyRows(userID, importRows, remoteRecords);
        pendingConflicts.forEach(({ operation, result }) => {
          const key = `${operation.type}:${operation.recordID}`;
          const match = preview.conflicts.find(conflict => keyOf(conflict.local) === key);
          if (match) {
            match.pendingOperation = operation;
            return;
          }
          preview.conflicts.push({
            local: { type: operation.type, recordID: operation.recordID, payload: operation.payload },
            remote: result.record,
            pendingOperation: operation
          });
        });
        if (cancelled) return;
        if (syncWorkRef.current.version !== initialMutationVersion) {
          setSyncInitAttempt(attempt => attempt + 1);
          return;
        }

        const countRows = (rows) => {
          const values = new Map();
          for (const row of rows) {
            if (Array.isArray(row.value)) values.set(row.key, [...(values.get(row.key) || []), ...row.value]);
          }
          return {
            trips: (values.get(LEGACY_TRIPS_KEY) || []).filter(item => !item?.localOnly).length,
            savedPlaces: (values.get(LEGACY_SAVED_PLACES_KEY) || []).length
          };
        };
        const activeRemote = remoteRecords.filter(record => !record.deletedAt);
        const remoteCounts = {
          trips: activeRemote.filter(record => record.type === 'trip').length,
          savedPlaces: activeRemote.filter(record => record.type === 'savedPlace').length
        };
        const needsDecision = preview.importable.length > 0 || preview.conflicts.length > 0 || preview.invalidEntries.length > 0;

        if (needsDecision) {
          syncRecordsRef.current = new Map(remoteRecords.map(record => [`${record.type}:${record.recordID}`, record]));
          setSyncMigration({
            userID,
            rows: importRows,
            completionMarker,
            recoveredCount,
            preview,
            remoteRecords,
            restoredLinks, guestTrips: guest.trips,
            localRows: [...localRows, ...guestRows],
            legacyCloudRows,
            localCounts: countRows([...localRows, ...guestRows]),
            legacyCloudCounts: countRows(legacyCloudRows),
            remoteCounts
          });
          setSyncStatus('local-only');
        } else {
          writeStoredJson(`${SYNC_MIGRATION_COMPLETED_PREFIX}${userID}`, completionMarker);
          hydrateSyncRecords(userID, remoteRecords, restoredLinks);
        }
      } catch (error) {
        if (cancelled) return;
        console.error('Supabase v2 sync initialization failed:', error);
        setSyncStatus('error');
      } finally {
        if (!cancelled) setIsLoadingDB(false);
      }
    };

    initCloudDB();
    return () => { cancelled = true; };
  // Read the device snapshot only when the authenticated account changes.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [session?.user?.id, syncInitAttempt]);

  useEffect(() => {
    const userID = session?.user?.id;
    if (!userID || syncMigration || isLoadingDB) return;
    const retry = () => {
      if (syncReadyUserRef.current !== userID) setSyncInitAttempt(attempt => attempt + 1);
    };
    window.addEventListener('online', retry);
    return () => window.removeEventListener('online', retry);
  }, [session?.user?.id, syncMigration, isLoadingDB]);

  // Pull account changes made by the native app when this web page becomes
  // visible again. Pending web edits are flushed first and are never replaced
  // while they are still queued or in conflict.
  useEffect(() => {
    const userID = session?.user?.id;
    if (!userID || holdRefresh || isLoadingDB || syncMigration || syncReadyUserRef.current !== userID) return;

    let cancelled = false;
    let refreshing = false;
    const refreshAccountRecords = async () => {
      const work = syncWorkRef.current;
      if (cancelled || refreshing || !navigator.onLine || document.visibilityState === 'hidden' || work.active || work.dirty.trip || work.dirty.savedPlace) return;
      const version = work.version;
      refreshing = true;
      try {
        const repository = getSyncV2Repository();
        if ((await repository.listPendingOperations(userID)).length > 0) return;

        const remoteRecords = await repository.listAllRecords(userID);
        if (cancelled || syncReadyUserRef.current !== userID || work.version !== version || work.active || work.dirty.trip || work.dirty.savedPlace) return;
        if ((await repository.listPendingOperations(userID)).length > 0) return;
        if (cancelled || syncReadyUserRef.current !== userID || work.version !== version || work.active || work.dirty.trip || work.dirty.savedPlace) return;
        if (syncRecordsUnchanged(syncRecordsRef.current, remoteRecords)) return;
        hydrateSyncRecords(userID, remoteRecords);
      } catch (error) {
        if (!cancelled) {
          console.error('Could not refresh account records from the native app:', error);
          setSyncStatus('error');
        }
      } finally {
        refreshing = false;
      }
    };

    window.addEventListener('focus', refreshAccountRecords);
    document.addEventListener('visibilitychange', refreshAccountRecords);
    const timer = window.setInterval(refreshAccountRecords, 10000);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
      window.removeEventListener('focus', refreshAccountRecords);
      document.removeEventListener('visibilitychange', refreshAccountRecords);
    };
  }, [session?.user?.id, hydrateSyncRecords, getSyncV2Repository, holdRefresh, isLoadingDB, syncMigration]);

  // A draft and its local trip are written together. Never replace a draft
  // with a poll, even when the request started in a different tab.
  useEffect(() => {
    if (holdRefresh || !isOnline || isLoadingDB || syncMigration) return;
    const links = JSON.parse(sharedWork);
    if (!links.length) return;
    let cancelled = false;
    let polling = false;
    const actor = session?.user?.id ?? null;
    const refresh = async () => {
      if (cancelled || polling || !navigator.onLine) return;
      polling = true;
      try {
        await Promise.all(links.map(([id]) => withTripLock(async () => {
          if (cancelled || restoreOwnerRef.current !== actor) return;
          const sent = readDeviceTrips().find(trip => trip.sharedId === id);
          if (!sent || (sent.sharedDraft && sent.sharedDraft.actor !== actor)) return;
          const result = await exchangeSchedule(sent, requestSharedTripApi);
          if (!result) return;
          const reservationOwners = result.incoming && removedPlaces(sent, result.incoming).length
            ? await localReservationOwners(actor, sent.id) : undefined;
          await withTripLock(() => {
            if (restoreOwnerRef.current !== actor || (cancelled && result.incoming)) return;
            const latest = readDeviceTrips();
            const current = latest.find(trip => trip.sharedId === id);
            const next = finishExchange(current, sent, result, { actor, reservationOwners });
            if (!current || next === current) return;
            const updated = latest.map(trip => trip === current ? next : trip);
            if (writeStoredJson(tripsKey, updated)) setTrips(updated);
            else setSyncStatus('error');
          }, undefined, { tripsKey });
        }, 'tripplot.share.' + id)));
      } catch {
        if (!cancelled) setSyncStatus('error');
      } finally {
        polling = false;
      }
    };
    void refresh();
    const timer = window.setInterval(refresh, 15000);
    return () => { cancelled = true; window.clearInterval(timer); };
  }, [tripsKey, readDeviceTrips, holdRefresh, sharedWork, isOnline, isLoadingDB, syncMigration, session?.user?.id]);

  // Only replace a passive guest list. Editors retain their original baseline
  // so a simultaneous edit can be detected at save time.
  useEffect(() => {
    if (session?.user?.id || activeTripId || editingTripId || showEditTripModal || promptTrip) return;
    const refreshList = event => {
      if (event.key === tripsKey && event.newValue !== null) {
        try { setTrips(readDeviceTrips()); } catch { setSyncStatus('error'); }
      }
    };
    window.addEventListener('storage', refreshList);
    return () => window.removeEventListener('storage', refreshList);
  }, [session?.user?.id, activeTripId, editingTripId, showEditTripModal, promptTrip, tripsKey, readDeviceTrips]);

  // Exchange Rates
  useEffect(() => {
    fetch('https://open.er-api.com/v6/latest/KRW')
      .then(res => res.json())
      .then(data => {
        if (data && data.rates) {
          setExchangeRates(data.rates);
          const updatedAt = data.time_last_update_unix
            ? new Date(data.time_last_update_unix * 1000)
            : new Date();
          setExchangeRateInfo({ date: formatLocalDate(updatedAt), source: '자동 환율' });
        }
      })
      .catch(err => console.error("Exchange rate fetch failed", err));
  }, []);

  // --- DERIVED STATE ---
  const isReadOnlyTrip = Boolean(readOnlySharedTrip);
  const activeTrip = isReadOnlyTrip
    ? readOnlySharedTrip
    : (trips || []).find(t => String(t.id) === String(activeTripId));
  const itinerary = useMemo(() => activeTrip?.itinerary || [], [activeTrip]);
  const itineraryDayNumbers = useMemo(() => itinerary.map(plan => parseDay(plan.day)).filter(Boolean), [itinerary]);
  const visibleItineraryDay = itineraryFilter === 'reserve' || itineraryDayNumbers.includes(itineraryFilter) ? itineraryFilter : null;
  const [itineraryNames, setItineraryNames] = useState(null);
  const resolvedItineraryNames = itineraryNames?.tripId === activeTripId ? itineraryNames?.names : undefined;
  const rememberItineraryPlaceName = useCallback((id, name) => {
    setItineraryNames(current => {
      const names = current?.tripId === activeTripId ? current?.names : undefined;
      if (names?.get(id) === name) return current;
      return { tripId: activeTripId, names: new Map(names).set(id, name) };
    });
  }, [activeTripId]);

  const reserveItems = useMemo(() => activeTrip?.reserveItems || [], [activeTrip]);
  const { getPoint, ready: coordinatesReady } = useMapPlaceCoordinates({
    maps: window.google?.maps, itinerary, reserveItems, favorites
  });
  const pendingMemoryMapFocus = useMemo(() => pendingFocusPlace === selectedPlace ? getPoint(pendingFocusPlace) : null,
    [getPoint, pendingFocusPlace, selectedPlace]);
  const mapRouteGroups = useMemo(() => buildItineraryRouteGroups({ itinerary, activeDay, showFullRoute, getPoint }),
    [itinerary, activeDay, showFullRoute, getPoint]);
  const mapRoadRoutes = useItineraryRoadRoutes({
    groups: mapRouteGroups,
    settings: mapRouteSettings,
    session,
    isReady: coordinatesReady && Boolean(map) && shouldRenderMapPane({ isBottomNavigationViewport, mapVisible: mobileRootPresentation.mapVisible })
  });
  const budgetSettings = useMemo(() => activeTrip?.budgetSettings || { limitKRW: 1000000, travelCurrency: 'USD', exchangeRates: {}, categoryBudgets: {} }, [activeTrip?.budgetSettings]);
  const expenses = useMemo(() => activeTrip?.expenses || [], [activeTrip]);
  const settlementParticipants = useMemo(() => normalizeSettlementParticipants(activeTrip?.settlementParticipants), [activeTrip]);
  const createTripDayCount = tripDayCount(createTripData.startDate, createTripData.endDate);
  const editedTrip = trips.find(trip => trip.id === editingTripId);
  const editTripDayCount = tripDayCount(editTripData.startDate, editTripData.endDate);

  const getExpenseAmountKRW = (expense, settings = budgetSettings) => getExpenseKRW(expense, exchangeRates, settings);

  /* eslint-disable react-hooks/exhaustive-deps */
  const settlementResult = useMemo(() => calculateSettlement(
    expenses,
    settlementParticipants,
    (_amount, _currency, expense) => getExpenseAmountKRW(expense)
  ), [expenses, settlementParticipants, exchangeRates, budgetSettings]);
  /* eslint-enable react-hooks/exhaustive-deps */

  const getTodayExpenseDay = (trip) => {
    const availableDays = (trip?.itinerary || [])
      .map(day => parseDay(day.day))
      .filter(day => day > 0);
    if (!trip?.startDate || availableDays.length === 0) return 1;

    const todayDay = tripDayCount(trip.startDate, formatLocalDate(new Date()));
    return availableDays.includes(todayDay) ? todayDay : 1;
  };

  const openBudget = () => {
    const selection = getTripSubviewNavigationSelection({
      viewMode: 'budget',
      activeTripId,
      isBottomNavigationViewport
    });
    if (!selection) return;
    setIsMobileHeaderHidden(false);
    setMobileRootTab(selection.rootTab);
    setExpenseInput(current => current.desc || current.amount ? current : ({
      ...current, day: getTodayExpenseDay(activeTrip), time: getCurrentTimeInputValue()
    }));
    setViewMode(selection.viewMode);
    updateTabSnapshot(selection.rootTab, { viewMode: selection.viewMode, activeTripId: selection.activeTripId });
  };

  const requestNotificationPermission = async () => {
    if (typeof Notification === 'undefined') return 'unsupported';
    const permission = Notification.permission === 'default'
      ? await Notification.requestPermission()
      : Notification.permission;
    setNotificationPermission(permission);
    return permission;
  };

  const toggleTripReminders = async () => {
    if (!activeTrip) return;
    if (activeTrip.reminders?.enabled) {
      await updateActiveTrip({ reminders: { ...activeTrip.reminders, enabled: false } });
      return;
    }
    const permission = await requestNotificationPermission();
    if (permission !== 'granted') {
      setModalConfig({ type: 'error', title: '알림 권한이 필요합니다', message: '브라우저 설정에서 알림 권한을 허용한 뒤 다시 시도해주세요.' });
      setShowCustomModal(true);
      return;
    }
    await updateActiveTrip({ reminders: { enabled: true, minutesBefore: activeTrip.reminders?.minutesBefore || 30 } });
  };

  useEffect(() => {
    if (!activeTrip?.reminders?.enabled || notificationPermission !== 'granted') return undefined;

    const checkReminders = () => {
      if (!activeTrip.startDate) return;
      const now = new Date();
      const minutesBefore = Number(activeTrip.reminders.minutesBefore) || 30;
      for (const day of activeTrip.itinerary || []) {
        for (const item of day.items || []) {
          if (!item.time) continue;
          const target = new Date(`${activeTrip.startDate}T${item.time}:00`);
          target.setDate(target.getDate() + (parseDay(day.day) - 1));
          const difference = (target.getTime() - now.getTime()) / 60000;
          if (difference >= 0 && difference <= minutesBefore) {
            const reminderKey = `travelplaner-reminder-${activeTrip.id}-${day.day}-${item.id}-${target.toISOString().slice(0, 10)}`;
            if (readStoredJson(reminderKey, false)) continue;
            new Notification(`${item.displayName || item.name || '일정'} 출발 알림`, {
              body: `${day.day}일차 ${item.time} 일정이 ${Math.ceil(difference)}분 후 시작됩니다.`,
              icon: '/favicon.svg'
            });
            writeStoredJson(reminderKey, true);
          }
        }
      }
    };

    checkReminders();
    const timer = window.setInterval(checkReminders, 60000);
    return () => window.clearInterval(timer);
  }, [activeTrip, notificationPermission]);

  // Natively translate and sort currencies
  const getCurrencyNameKO = (code) => {
    try {
      return new Intl.DisplayNames(['ko'], { type: 'currency' }).of(code) || code;
    } catch {
      return code;
    }
  };

  const getCountryFromAddress = (address) => {
    if (!address) return '기타';
    
    // 1. Check for South Korea specific keywords (provinces, cities)
    const krKeywords = ['강원', '경기', '서울', '인천', '부산', '대구', '광주', '대전', '울산', '세종', '충북', '충남', '전북', '전남', '경북', '경남', '제주', '대한민국'];
    if (krKeywords.some(k => address.includes(k))) return '대한민국';

    // 2. Check if the address contains any of our known countries
    const knownCountries = Object.keys(countryToCurrency);
    for (const c of knownCountries) {
      if (address.includes(c)) return c;
    }

    // 3. Fallback to parsing by comma
    const parts = address.split(',').map(p => p.trim());
    let country = parts[parts.length - 1];
    
    // Clean up common noise (postal codes, Plus Codes, etc.)
    country = country.replace(/[0-9]{5,}/g, '') 
                     .replace(/[A-Z0-9]{4}\+[A-Z0-9]{2,}/g, '') 
                     .trim();
    
    if (country.length > 10 || !country) {
      const firstPart = parts[0].split(' ')[0];
      if (knownCountries.includes(firstPart)) return firstPart;
      return '기타';
    }

    return country;
  };

  const getRegionFromAddress = (address, country = '') => {
    if (!address) return '지역 미분류';

    const parts = String(address)
      .split(',')
      .map(part => normalizeRegionLabel(part.replace(/[0-9]{5,}/g, '').trim()))
      .filter(Boolean);
    if (parts.length === 0) return '지역 미분류';

    const countryIndex = parts.findIndex(part => part === country);
    const partsBeforeCountry = countryIndex > 0 ? parts.slice(0, countryIndex) : parts;
    const candidate = partsBeforeCountry[partsBeforeCountry.length - 1];

    if (!candidate || candidate === country || /^[A-Z0-9]{4,}\+[A-Z0-9]{2,}$/i.test(candidate)) {
      return '지역 미분류';
    }
    return candidate;
  };

  const getActualDateForDay = (startDate, dayNumber) => {
    if (!startDate) return '';
    try {
      const date = new Date(startDate + "T00:00:00");
      date.setDate(date.getDate() + (dayNumber - 1));
      return date.toLocaleDateString('ko-KR', { month: 'short', day: 'numeric', weekday: 'short' });
    } catch {
      return '';
    }
  };

  const [savedPlacesMaps, setSavedPlacesMaps] = useState(null);
  const savedPlaceEntries = useMemo(() => getSavedPlaceEntries(favorites, getPoint), [favorites, getPoint]);
  const groupedFavorites = useMemo(() => {
    const groups = Object.create(null);
    savedPlaceEntries.forEach(entry => {
      const { place, address } = entry;
      const addressGrouping = getPlaceAddressGrouping(
        place.addressComponents || place.address_components
      );
      const country = place.country || addressGrouping.country || getCountryFromAddress(address) || '기타';
      const region = normalizeRegionLabel(place.region) || addressGrouping.region || getRegionFromAddress(address, country) || '지역 미분류';
      if (!groups[country]) groups[country] = Object.create(null);
      if (!groups[country][region]) groups[country][region] = [];
      groups[country][region].push(entry);
    });
    return groups;
  }, [savedPlaceEntries]);

  const toggleCountry = (country) => {
    setExpandedCountries(prev => ({
      ...prev,
      [country]: !prev[country]
    }));
  };

  const toggleRegion = (country, region) => {
    const key = `${country}::${region}`;
    setExpandedRegions(prev => ({
      ...prev,
      [key]: !prev[key]
    }));
  };

  const preserveLocalSyncSnapshot = (migration) => {
    const tripSnapshot = localStorage.getItem(tripsKey);
    const placeSnapshot = localStorage.getItem(placesKey);
    const conflicts = migration.preview?.conflicts || [];
    if (!tripSnapshot && !placeSnapshot && !conflicts.length) return true;
    return writeStoredJson(`${LOCAL_SYNC_BACKUP_PREFIX}${migration.userID}_${Date.now()}`, {
      savedAt: new Date().toISOString(),
      tripsRaw: tripSnapshot,
      savedPlacesRaw: placeSnapshot,
      conflicts
    });
  };

  const handleImportSafeSyncData = async () => {
    if (!syncMigration) return;
    setIsSyncMigrationBusy(true);
    try {
      if (!preserveLocalSyncSnapshot(syncMigration)) throw new Error('기기 데이터 백업 공간이 부족합니다. 저장 공간을 확보한 뒤 다시 시도해주세요.');
      const repository = getSyncV2Repository();
      const result = await repository.importLegacyRows(syncMigration.userID, syncMigration.rows);
      await repository.discardPendingOperations(
        syncMigration.userID,
        (syncMigration.preview?.conflicts || []).map(conflict => `${conflict.local.type}:${conflict.local.recordID}`)
      );
      const remoteRecords = await repository.listAllRecords(syncMigration.userID);
      if (restoreOwnerRef.current !== syncMigration.userID) return;
      if (!writeStoredJson(`${SYNC_MIGRATION_COMPLETED_PREFIX}${syncMigration.userID}`, syncMigration.completionMarker)) {
        throw new Error('이 기기에 이전 완료 상태를 저장하지 못했습니다. 저장 공간을 확인해주세요.');
      }
      const importedIDs = new Set(result.imported.filter(record => record.type === 'trip').map(record => record.recordID));
      hydrateSyncRecords(syncMigration.userID, remoteRecords, [
        ...syncMigration.restoredLinks, ...syncMigration.guestTrips.filter(trip => importedIDs.has(String(trip.id)))
      ]);
      setSyncMigration(null);
      const importedTrips = result.imported.filter(record => record.type === 'trip').length;
      const importedPlaces = result.imported.filter(record => record.type === 'savedPlace').length;
      if (importedTrips > 0 || importedPlaces > 0) setMergeNotice({ trips: importedTrips, favorites: importedPlaces });
      if (result.conflicts.length > 0 || result.duplicates.some(item => !item.identical)) {
        setSyncConflictNotice({
          conflicts: result.conflicts.length || result.duplicates.filter(item => !item.identical).length,
          signature: `migration:${syncMigration.userID}:${Date.now()}`,
          kind: 'migration'
        });
      }
    } catch (error) {
      console.error('Legacy sync import failed:', error);
      setSyncMigration(current => current ? { ...current, error: error.message || '가져오기를 완료하지 못했습니다.' } : current);
      setSyncStatus('error');
    } finally {
      setIsSyncMigrationBusy(false);
    }
  };

  const handleUseDeviceSyncData = async () => {
    if (!syncMigration) return;
    setIsSyncMigrationBusy(true);
    try {
      if (!preserveLocalSyncSnapshot(syncMigration)) throw new Error('기기 데이터 백업 공간이 부족합니다. 저장 공간을 확보한 뒤 다시 시도해주세요.');
      const repository = getSyncV2Repository();
      const keyOf = item => `${item.type}:${item.recordID}`;
      const reviewed = new Map(syncMigration.remoteRecords.map(record => [keyOf(record), record]));
      const deviceEntries = convertLegacyUserStateRows(syncMigration.userID, syncMigration.localRows).records;
      const deviceByKey = new Map(deviceEntries.map(entry => [keyOf(entry), entry]));
      const choices = new Map();
      for (const conflict of syncMigration.preview.conflicts) {
        const key = keyOf(conflict.local);
        const device = deviceByKey.get(key);
        choices.set(key, {
          local: device ?? conflict.local,
          remote: reviewed.get(key),
          pendingOperation: device ? null : conflict.pendingOperation
        });
      }
      const resolved = await repository.applyReviewedDeviceChoices(syncMigration.userID, [...choices.values()]);
      if (resolved.some(({ result }) => result.status === 'conflict')) {
        // Restart against a new snapshot while keeping the backed-up local choices.
        setSyncInitAttempt(attempt => attempt + 1);
        return;
      }
      const rows = excludeSyncRows(syncMigration.userID, syncMigration.rows, new Set(choices.keys()));
      const result = await repository.importLegacyRows(syncMigration.userID, rows);
      if (result.conflicts.length > 0) {
        setSyncInitAttempt(attempt => attempt + 1);
        return;
      }
      const remoteRecords = await repository.listAllRecords(syncMigration.userID);
      if (restoreOwnerRef.current !== syncMigration.userID) return;
      if (!writeStoredJson(`${SYNC_MIGRATION_COMPLETED_PREFIX}${syncMigration.userID}`, syncMigration.completionMarker)) {
        throw new Error('이 기기에 이전 완료 상태를 저장하지 못했습니다. 저장 공간을 확인해주세요.');
      }
      const importedIDs = new Set(result.imported.filter(record => record.type === 'trip').map(record => record.recordID));
      hydrateSyncRecords(syncMigration.userID, remoteRecords, [
        ...syncMigration.restoredLinks, ...syncMigration.guestTrips.filter(trip => importedIDs.has(String(trip.id)))
      ]);
      setSyncMigration(null);
      const importedTrips = result.imported.filter(record => record.type === 'trip').length;
      const importedPlaces = result.imported.filter(record => record.type === 'savedPlace').length;
      if (importedTrips > 0 || importedPlaces > 0) setMergeNotice({ trips: importedTrips, favorites: importedPlaces });
    } catch (error) {
      console.error('Device sync data selection failed:', error);
      setSyncMigration(current => current ? { ...current, error: error.message || '기기 자료를 반영하지 못했습니다.' } : current);
      setSyncStatus('error');
    } finally {
      setIsSyncMigrationBusy(false);
    }
  };

  const handleUseCloudSyncData = async () => {
    if (!syncMigration) return;
    setIsSyncMigrationBusy(true);
    try {
      if (!preserveLocalSyncSnapshot(syncMigration)) throw new Error('기기 데이터 백업 공간이 부족합니다. 저장 공간을 확보한 뒤 다시 시도해주세요.');
      const repository = getSyncV2Repository();
      await repository.discardPendingOperations(syncMigration.userID);
      const remoteRecords = await repository.listAllRecords(syncMigration.userID);
      if (restoreOwnerRef.current !== syncMigration.userID) return;
      if (!writeStoredJson(`${SYNC_MIGRATION_COMPLETED_PREFIX}${syncMigration.userID}`, syncMigration.completionMarker)) {
        throw new Error('이 기기에 이전 완료 상태를 저장하지 못했습니다. 저장 공간을 확인해주세요.');
      }
      hydrateSyncRecords(syncMigration.userID, remoteRecords, syncMigration.restoredLinks);
      setSyncMigration(null);
    } catch (error) {
      console.error('Could not load account sync records:', error);
      setSyncMigration(current => current ? { ...current, error: error.message || '계정 자료를 불러오지 못했습니다.' } : current);
      setSyncStatus('error');
    } finally {
      setIsSyncMigrationBusy(false);
    }
  };

  const handleDeferSyncMigration = () => {
    syncReadyUserRef.current = '';
    setSyncMigration(null);
    setSyncStatus(session?.user?.id ? 'local-only' : 'saved');
  };

  const markSyncMutation = (type) => {
    const work = syncWorkRef.current;
    work.version += 1;
    work.generation[type] += 1;
    work.dirty[type] = true;
    return work.generation[type];
  };

  const syncUserRecordCollection = async (type, items, userID, generation) => {
    if (!userID || syncReadyUserRef.current !== userID) return true;
    if (!isOnline) {
      setSyncStatus('offline');
      return false;
    }

    const validItems = (items || []).filter(item => type !== 'trip' || !item?.localOnly);
    const nextItems = validItems
      .filter(item => item?.id !== undefined && item?.id !== null && String(item.id).trim())
      .map(item => copySyncValue(type === 'trip' ? getPrivateCloudTrip(item) : item));
    const work = syncWorkRef.current;
    work.active += 1;
    const execute = async () => {
      try {
        if (syncReadyUserRef.current !== userID) return false;
        const repository = getSyncV2Repository();
        const pendingResults = await repository.resumePendingOperations(userID);
        if (syncReadyUserRef.current !== userID) return false;
        for (const { operation, result } of pendingResults) {
          if (result.record && ['applied', 'replayed'].includes(result.status)) {
            const key = `${operation.type}:${operation.recordID}`;
            syncRecordsRef.current.set(key, result.record);
            syncBaselineRef.current.set(key, { record: result.record, payload: operation.deletedAt ? null : operation.payload });
          }
        }
        const changes = planCollectionChanges(type, userID, syncBaselineRef.current, nextItems);
        const conflicts = new Map(pendingResults.filter(({ result }) => result.status === 'conflict').map(entry => [
          `${entry.operation.type}:${entry.operation.recordID}`, entry
        ]));
        for (const change of changes) {
          if (syncReadyUserRef.current !== userID) return false;
          const key = `${type}:${change.recordID}`;
          if (conflicts.has(key)) continue;
          const result = await repository.applyOperation({
            userID,
            type,
            recordID: change.recordID,
            expectedRevision: change.expectedRevision,
            operationID: makeEntityId(),
            payload: change.payload,
            deletedAt: change.deleted ? new Date().toISOString() : null
          });
          if (syncReadyUserRef.current !== userID) return false;
          if (result.status === 'conflict') {
            conflicts.set(key, { result });
            continue;
          }
          if (result.record) {
            syncRecordsRef.current.set(key, result.record);
            syncBaselineRef.current.set(key, { record: result.record, payload: change.payload });
          }
        }
        if (work.generation[type] === generation) work.dirty[type] = false;
        await persistSyncCheckpoint(userID);
        if (conflicts.size) {
          work.blocked = true;
          const revisions = [...conflicts].map(([key, entry]) => `${key}:${entry.result.record?.revision || 0}`).sort();
          setSyncConflictNotice({ conflicts: conflicts.size, signature: `v2:${revisions.join('|')}`, kind: 'revision' });
          setSyncStatus('local-only');
          return false;
        }
        return true;
      } catch (error) {
        console.error('V2 data sync failed:', error);
        setSyncStatus('error');
        return false;
      }
    };
    const queued = work.queue.then(execute, execute);
    work.queue = queued;
    try { return await queued; }
    finally { work.active -= 1; }
  };

  const syncFavoritesToCloud = async (newFavs) => {
    if (restoreOwnerRef.current !== actorID) return;
    const generation = markSyncMutation('savedPlace');
    setSyncStatus('saving');
    const safeFavs = (newFavs || []).map(favorite => (
      favorite?.id ? favorite : { ...favorite, id: makeEntityId() }
    ));
    setFavorites(safeFavs);
    if (!writeStoredJson(placesKey, safeFavs)) {
      setSyncStatus("error");
      return;
    }

    if (!isOnline) {
      setSyncStatus('offline');
      return;
    }
    
    if (session?.user?.id && syncReadyUserRef.current === session.user.id) {
      const synced = await syncUserRecordCollection('savedPlace', safeFavs, session.user.id, generation);
      if (!synced) return;
    } else if (session?.user?.id) {
      setSyncStatus('local-only');
      return;
    }
    setSyncStatus('saved');
  };

  const saveFavorites = (newFavs) => {
    syncFavoritesToCloud(newFavs);
  };

  const updateFavoriteCurrencies = (nextCurrencies) => {
    const safeCurrencies = Array.from(new Set(
      (nextCurrencies || []).filter(code => SUPPORTED_CURRENCY_CODES.includes(code))
    ));
    setFavoriteCurrencies(safeCurrencies);
    writeStoredJson(currenciesKey, safeCurrencies);
  };

  const addFavoriteCurrency = (code) => {
    if (!code || !SUPPORTED_CURRENCY_CODES.includes(code)) return;
    updateFavoriteCurrencies([...(favoriteCurrencies || []), code]);
  };

  const removeFavoriteCurrency = (code) => {
    updateFavoriteCurrencies((favoriteCurrencies || []).filter(currencyCode => currencyCode !== code));
  };

  const syncTripsToCloud = async (newTrips, {
    requireLocalSave = false, onLocalSave, resolution, prepare, duplicate
  } = {}) => {
    const actor = session?.user?.id ?? null;
    setSyncStatus('saving');
    let generation;
    let saved;
    // An edit can still be waiting for another tab or its media copies.
    // Prompt only until this device has saved it, never for background sync.
    const warnOnLeave = event => {
      event.preventDefault();
      event.returnValue = true;
    };
    if (newTrips !== trips || prepare || resolution) window.addEventListener('beforeunload', warnOnLeave);
    try {
      saved = await withTripLock(async () => {
        if (restoreOwnerRef.current !== actor) throw new Error('계정이 변경되었습니다. 여행을 다시 열어 주세요.');
        const latest = readDeviceTrips(trips);
        const copies = duplicate ? [duplicate] : [];
        const onCopy = (source, target) => copies.push({ source, target });
        const merged = prepare ? prepare(latest) : mergeTripEdits(trips, newTrips, latest, actor, onCopy);
        if (resolution) {
          const { trip, choice } = resolution;
          const current = latest.find(item => item.id === trip.id);
          if (current?.sharedDraft?.version !== trip.sharedDraft.version || current.sharedDraft.actor !== actor) {
            setTrips(latest);
            return null;
          }
          merged.trips = latest.map(item => item === current ? resolveShare(item, choice) : item);
          if (choice === 'server') {
            const copy = privateCopy(current);
            onCopy(current, copy);
            merged.trips.unshift(copy);
          }
        }
        let undoMedia;
        if (copies.length) {
          const snapshot = localStorage.getItem(tripsKey);
          undoMedia = await copyLocalMedia(actor, copies);
          if (restoreOwnerRef.current !== actor || localStorage.getItem(tripsKey) !== snapshot) {
            await undoMedia();
            throw new Error('복사하는 동안 자료가 바뀌었습니다. 최신 여행에서 다시 시도해 주세요.');
          }
        }
        if (!writeStoredJson(tripsKey, merged.trips)) {
          await undoMedia?.();
          throw new Error('기기 저장 공간을 확인한 뒤 다시 시도해 주세요.');
        }
        generation = markSyncMutation('trip');
        setTrips(merged.trips);
        if (merged.conflicts) {
          setModalConfig({
            type: 'error', title: '다른 탭에서 먼저 수정했어요',
            message: '최신 여행을 덮어쓰지 않았습니다. 겹친 수정은 내 수정본으로 따로 보관하며 다른 탭에서 수정한 여행은 삭제하지 않습니다.'
          });
          setShowCustomModal(true);
        }
        return merged.trips;
      }, undefined, { tripsKey });
      if (!saved) {
        setSyncStatus('saved');
        return;
      }
      onLocalSave?.();
    } catch (error) {
      setSyncStatus('error');
      if (requireLocalSave) throw error;
      setModalConfig({ type: 'error', title: '기기에 저장하지 못했어요', message: error.message });
      setShowCustomModal(true);
      return;
    } finally {
      window.removeEventListener('beforeunload', warnOnLeave);
    }
    if (!isOnline) {
      setSyncStatus('offline');
      return;
    }
    if (actor && syncReadyUserRef.current === actor) {
      const synced = await syncUserRecordCollection('trip', saved, actor, generation);
      if (!synced) return;
    } else if (actor) {
      setSyncStatus('local-only');
      return;
    }
    if (generation === syncWorkRef.current.generation.trip) setSyncStatus('saved');
  };

  const resolveLinkEdit = (trip, choice) => {
    void syncTripsToCloud(trips, { resolution: { trip, choice } });
  };

  useEffect(() => {
    const userID = session?.user?.id;
    if (!isOnline || !userID || syncReadyUserRef.current !== userID) return;
    void syncTripsToCloud(trips);
    void syncFavoritesToCloud(favorites);
  // Retry local snapshots after a network transition; the V2 repository compares revisions before writing.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOnline, session?.user?.id]);

  // Retry transient failures while online. A revision conflict needs an
  // explicit resolution instead of repeated automatic writes.
  useEffect(() => {
    const userID = session?.user?.id;
    if (!isOnline || !userID || isLoadingDB || syncMigration || syncReadyUserRef.current !== userID) return;
    const timer = window.setInterval(() => {
      const work = syncWorkRef.current;
      if (work.active || work.blocked || document.visibilityState === 'hidden') return;
      if (work.dirty.trip) void syncTripsToCloud(trips);
      if (work.dirty.savedPlace) void syncFavoritesToCloud(favorites);
    }, 10000);
    return () => window.clearInterval(timer);
  // Retry the most recent rendered snapshots, not an older closure.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOnline, session?.user?.id, isLoadingDB, syncMigration, trips, favorites]);

  const getSharedTripLink = (sharedId) => (
    typeof window === 'undefined'
      ? String(sharedId || '')
      : `${window.location.origin}${window.location.pathname}?share=${encodeURIComponent(sharedId)}`
  );

  const copySharedTripLink = (sharedId, tripId) => {
    if (!sharedId) return;
    copyToClipboard(getSharedTripLink(sharedId), tripId, '공유 링크');
  };

  const shareTrip = async (tripId, { legacy = false, confirmed = false } = {}) => {
    const trip = (trips || []).find(t => t.id === tripId);
    if (!trip) return;
    if (trip.localOnly) {
      setModalConfig({ type: 'error', title: '로컬 테스트 데이터', message: '로컬 테스트 여행은 공유하거나 데이터베이스에 저장할 수 없습니다.' });
      setShowCustomModal(true);
      return;
    }
    if (trip.sharedId) {
      copySharedTripLink(trip.sharedId, tripId);
      return;
    }

    if (session?.user?.id && !legacy) {
      setTeamSource({ actor: session.user.id, trip });
      return;
    }
    if (!confirmed) {
      setSharePrompt({ id: tripId, actor: session?.user?.id ?? null });
      return;
    }
    try {
      const storeLink = result => syncTripsToCloud(trips, {
        requireLocalSave: true,
        prepare: latest => ({ trips: attachLink(latest, trip, result) })
      });
      const data = await publishLink(trip, requestSharedTripApi, storeLink, session?.access_token);
      copySharedTripLink(data.id, tripId);
      
      setHasTriggeredToast(true);
      setShowShareToast(true);
      setTimeout(() => setShowShareToast(false), 5000);
    } catch (err) {
      console.error("Sharing failed detail:", err);
      setModalConfig({ type: 'error', title: '공유 실패', message: `공유에 실패했습니다: ${err.message || "네트워크나 데이터베이스 설정을 확인해주세요."}` });
      setShowCustomModal(true);
    }
  };

  const canManageLink = trip => Boolean(trip?.sharedId && !isCollaborativeCopy(trip) &&
    (trip.sharedManagementToken || session?.user?.id));

  const confirmStopSharingTrip = trip => {
    if (!canManageLink(trip)) return;
    setSharePrompt({ id: trip.id, actor: session?.user?.id ?? null, revokeId: trip.sharedId });
  };

  const stopSharingTrip = async (tripId, expectedId) => {
    const trip = trips.find(item => item.id === tripId);
    if (!trip?.sharedId || trip.sharedId !== expectedId) return;
    if (!trip.sharedManagementToken && !session?.access_token) {
      setModalConfig({
        type: 'error',
        title: '공유 해제 불가',
        message: '이 기기에는 공유 생성자용 관리 정보가 없습니다. 공유를 만든 기기에서 해제하거나 생성에 사용한 계정으로 로그인해주세요.'
      });
      setShowCustomModal(true);
      return;
    }

    try {
      const latest = readDeviceTrips(trips);
      if (!latest.some(item => item.id === tripId && item.sharedId === expectedId)) {
        setTrips(latest);
        throw new Error('다른 탭에서 공유 링크가 변경되었습니다. 최신 여행에서 다시 확인해 주세요.');
      }
      await revokeLink(trip, requestSharedTripApi, session?.access_token);
      await syncTripsToCloud(trips, {
        requireLocalSave: true, prepare: latest => ({ trips: detachLink(latest, trip) })
      });
      setModalConfig({
        type: 'success',
        title: '공유 해제 완료',
        message: '공유 링크와 서버에 저장된 공유 사본을 삭제했습니다. 이 기기의 원본 여행은 그대로 유지됩니다.'
      });
      setShowCustomModal(true);
    } catch (error) {
      setModalConfig({
        type: 'error',
        title: '공유 해제 실패',
        message: error.message || '네트워크 상태를 확인한 뒤 다시 시도해주세요.'
      });
      setShowCustomModal(true);
    }
  };

  const openJoinTripModal = () => {
    setJoinTripCode('');
    setJoinTripError('');
    setShowJoinTripModal(true);
  };

  const cancelJoinTrip = () => {
    if (isJoiningTrip) return;
    setShowJoinTripModal(false);
    setJoinTripCode('');
    setJoinTripError('');
  };

  const pasteJoinTripCode = async () => {
    try {
      if (!navigator.clipboard?.readText) throw new Error('Clipboard unavailable');
      const clipboardText = await navigator.clipboard.readText();
      if (!clipboardText.trim()) {
        setJoinTripError('클립보드에 공유 코드가 없습니다.');
        return;
      }
      setJoinTripCode(clipboardText.trim());
      setJoinTripError('');
    } catch {
      setJoinTripError('클립보드에 접근할 수 없습니다. 공유 코드를 직접 입력해주세요.');
    }
  };

  const leaveSharedPreview = tripId => {
    // Returning to the app or accepting a link must survive a page reload.
    const url = new URL(window.location.href);
    url.searchParams.delete('share');
    window.history.replaceState(window.history.state, '', url);
    setReadOnlySharedTrip(null);
    setSharedViewError('');
    setShowJoinTripModal(false);
    setJoinTripCode('');
    if (tripId) {
      openItinerary(tripId);
      return;
    }
    setActiveTripId(null);
    setMobileRootTab('trips');
    setViewMode('trips');
    setIsMobileHeaderHidden(false);
    if (windowSize.width < 768) setSheetMode('full');
    updateTabSnapshot('trips', { viewMode: 'trips', activeTripId: null });
  };

  const joinSharedTrip = async () => {
    const input = joinTripCode.trim();
    let code = input;
    try {
      code = new URL(input, window.location.origin).searchParams.get('share') || input;
    } catch {
      code = input;
    }
    if (!code) {
      setJoinTripError('친구에게 받은 공유 코드를 입력해주세요.');
      return;
    }
    if (code.length < 10) {
      setJoinTripError('공유 코드가 너무 짧습니다. 코드를 다시 확인해주세요.');
      return;
    }

    setIsJoiningTrip(true);
    setJoinTripError('');

    try {
      const data = await requestSharedTripApi({ id: code.trim() });

      if (data.trip_data.shareMode === 'readOnly') {
        setReadOnlySharedTrip({ ...data.trip_data, sharedId: data.id });
        setActiveTripId(`readonly-${data.id}`);
        setMobileRootTab('trips');
        setViewMode('itinerary');
        setShowJoinTripModal(false);
        setJoinTripCode('');
        return;
      }

      const existing = trips.find(t => t.sharedId === data.id);
      if (existing && readOnlySharedTrip?.sharedId === data.id) {
        leaveSharedPreview(existing.id);
        return;
      }
      if (existing) {
        setJoinTripError('이미 참여 중인 여행입니다.');
        return;
      }

      const joinedTrip = withSyncDisplayDefaults({
        ...data.trip_data, sharedId: data.id, id: 'shared-' + data.id,
        sharedSourceTripID: data.trip_data.id
      });
      const newTrips = [joinedTrip, ...(trips || [])];
      await syncTripsToCloud(newTrips, { requireLocalSave: true });
      leaveSharedPreview(joinedTrip.id);
      setModalConfig({ type: 'success', title: '참여 완료', message: `'${joinedTrip.name}' 일정에 참여했습니다!` });
      setShowCustomModal(true);
    } catch (error) {
      setJoinTripError(error.message || '참여에 실패했습니다. 네트워크 상태와 공유 코드를 확인해주세요.');
    } finally {
      setIsJoiningTrip(false);
    }
  };

  const copyToClipboard = (text, id, copyLabel = '초대 코드') => {
    if (!text) return;
    
    const performCopy = async () => {
      try {
        if (navigator.clipboard && window.isSecureContext) {
          await navigator.clipboard.writeText(text);
          setModalConfig({ type: 'success', title: '복사 완료', message: `${copyLabel}가 클립보드에 복사되었습니다.` });
          setShowCustomModal(true);
        } else {
          // Fallback for non-secure contexts
          const textArea = document.createElement("textarea");
          textArea.value = text;
          document.body.appendChild(textArea);
          textArea.select();
          document.execCommand("copy");
          document.body.removeChild(textArea);
          setModalConfig({ type: 'success', title: '복사 완료', message: `${copyLabel}가 복사되었습니다.` });
          setShowCustomModal(true);
        }
        
        setCopiedId(id);
      } catch (err) {
        console.error("Copy failed:", err);
        setModalConfig({ type: 'error', title: '복사 실패', message: `${copyLabel} 복사에 실패했습니다. 수동으로 복사해주세요: ${text}` });
        setShowCustomModal(true);
      }
    };

    performCopy();
  };

  const copyImportTemplate = async () => {
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(LLM_IMPORT_TEMPLATE);
      } else {
        const textArea = document.createElement('textarea');
        textArea.value = LLM_IMPORT_TEMPLATE;
        textArea.setAttribute('readonly', '');
        textArea.style.position = 'fixed';
        textArea.style.opacity = '0';
        document.body.appendChild(textArea);
        textArea.select();
        document.execCommand('copy');
        document.body.removeChild(textArea);
      }
      setModalConfig({ type: 'success', title: '예시 형식 복사 완료', message: '복사한 JSON 예시를 현재 구독 중인 LLM의 대화창에 붙여넣고 여행 일정 작성을 요청하세요. 작성된 JSON을 이 창에 가져오면 여행 일정으로 저장할 수 있습니다.' });
      setShowCustomModal(true);
    } catch (error) {
      console.error('LLM template copy failed:', error);
      setModalConfig({ type: 'error', title: '예시 복사 실패', message: '복사에 실패했습니다. 아래 예시를 직접 선택해 복사해 주세요.' });
      setShowCustomModal(true);
    }
  };

  useEffect(() => {
    if (!pendingMemoryMapFocus) return;
    runOrQueueMapCameraAction(mapRef, pendingMapCameraActionRef, (activeMap) => {
      activeMap.panTo(pendingMemoryMapFocus);
      activeMap.setZoom(16);
    });
    setPendingFocusPlace(null);
  }, [pendingMemoryMapFocus]);

  useEffect(() => {
    const maps = window.google?.maps;
    if (!map || !maps || viewMode !== 'itinerary') return;
    const targetDay = parseDay(activeDay);
    const items = showFullRoute || !activeDay
      ? itinerary.flatMap(day => day.items || [])
      : activeDay === 'reserve' ? reserveItems : itinerary.find(day => parseDay(day.day) === targetDay)?.items || [];
    const coordinates = items.map(getPoint).filter(Boolean);
    if (!coordinates.length) return;
    if (coordinates.length === 1) {
      map.panTo(coordinates[0]);
      map.setZoom(15);
      return;
    }

    const bounds = new maps.LatLngBounds();
    coordinates.forEach(point => bounds.extend(point));
    const listener = maps.event.addListenerOnce(map, 'idle', () => {
      if (map.getZoom() > 16) map.setZoom(16);
    });
    map.fitBounds(bounds, 50);
    return () => listener.remove();
  }, [activeDay, itinerary, map, reserveItems, showFullRoute, viewMode, getPoint]);

  // --- TRIP DATA MUTATORS ---
  const rememberTripForUndo = (trip) => {
    if (!trip || isReadOnlyTrip) return;
    setUndoStack(previous => [
      ...previous.slice(-9),
      { tripId: trip.id, trip: JSON.parse(JSON.stringify(trip)), createdAt: Date.now() }
    ]);
  };

  const updateTrip = async (tripId, updates) => {
    if (!tripId || isReadOnlyTrip) return;
    const currentTrip = (trips || []).find(trip => trip.id === tripId);
    if (!currentTrip) return;
    rememberTripForUndo(currentTrip);
    // Calculate new state array based on existing state
    const nextTrips = (trips || []).map(t => t.id === tripId ? { ...t, ...updates, updatedAt: Date.now() } : t);
    
    // Sync to cloud and update local state
    await syncTripsToCloud(nextTrips);
  };

  const updateActiveTrip = updates => updateTrip(activeTripId, updates);

  const addDay = async () => {
    if (!activeTrip) return;
    if (itinerary.length >= 100) {
      setModalConfig({ type: "error", title: "일차를 더 추가할 수 없습니다", message: "여행 기간은 최대 100일까지 설정할 수 있습니다." });
      setShowCustomModal(true);
      return;
    }
    
    const newItinerary = [...itinerary, { day: itinerary.length + 1, items: [] }];
    const totalDays = newItinerary.length;
    const newEndDate = activeTrip.startDate
      ? getEndDateForDayCount(activeTrip.startDate, totalDays)
      : activeTrip.endDate;
    
    await updateActiveTrip({ 
      itinerary: newItinerary, 
      endDate: newEndDate 
    });
    
    setActiveDay(totalDays);
  };

  const deleteDay = async (dayNumber) => {
    if (!activeTrip) return;
    if (itinerary.length <= 1) {
      setModalConfig({ type: 'error', title: '일차를 삭제할 수 없습니다', message: '여행에는 최소 한 개의 일차가 필요합니다.' });
      setShowCustomModal(true);
      return;
    }

    const targetDay = parseDay(dayNumber);
    const newItinerary = itinerary
      .filter(day => parseDay(day.day) !== targetDay)
      .map((day, index) => ({ ...day, day: index + 1 }));
    const newEndDate = activeTrip.startDate
      ? getEndDateForDayCount(activeTrip.startDate, newItinerary.length)
      : activeTrip.endDate;

    const nextExpenses = expenses.map(expense => {
      const expenseDay = parseDay(expense.day);
      if (expenseDay === targetDay) return { ...expense, day: Math.max(0, targetDay - 1) };
      if (expenseDay > targetDay) return { ...expense, day: expenseDay - 1 };
      return expense;
    });
    await updateActiveTrip({ itinerary: newItinerary, endDate: newEndDate, expenses: nextExpenses });
    setActiveDay(Math.min(targetDay, newItinerary.length));
  };

  const saveItinerary = (newItinerary) => updateActiveTrip({ itinerary: newItinerary });
  const previewNearbyOrder = (dayPlan) => {
    if (!activeTripId || isReadOnlyTrip) return;
    setActiveDay(parseDay(dayPlan.day));
    setNearbyOrderPreview({ ...createNearbyOrderPreview(dayPlan, getPoint), tripId: activeTripId });
  };
  const applyNearbyOrder = () => {
    if (!nearbyOrderPreview || nearbyOrderPreview.tripId !== activeTripId || isReadOnlyTrip) return;
    const nextItinerary = applyNearbyOrderPreview(itinerary, nearbyOrderPreview);
    if (!nextItinerary) return;
    setNearbyOrderPreview(null);
    saveItinerary(nextItinerary);
  };
  const saveBudgetSettings = (newSettings) => updateActiveTrip({ budgetSettings: newSettings });
  const saveExpenses = (newExpenses) => updateActiveTrip({ expenses: newExpenses });
  const saveSettlementParticipants = (nextParticipants) => updateActiveTrip({
    settlementParticipants: normalizeSettlementParticipants(nextParticipants)
  });

  const addSettlementParticipant = () => {
    const name = settlementParticipantName.trim();
    if (!name || settlementParticipants.some(person => person.name === name)) return;
    saveSettlementParticipants([
      ...settlementParticipants,
      { id: makeEntityId(), name }
    ]);
    setSettlementParticipantName('');
  };

  const removeSettlementParticipant = (participantId) => {
    if (participantId === 'self') return;
    saveSettlementParticipants(settlementParticipants.filter(person => person.id !== participantId));
  };

  const undoLastChange = async () => {
    const lastChange = undoStack[undoStack.length - 1];
    if (!lastChange || isReadOnlyTrip) return;
    const restoredTrips = (trips || []).map(trip => (
      trip.id === lastChange.tripId ? lastChange.trip : trip
    ));
    setUndoStack(previous => previous.slice(0, -1));
    await syncTripsToCloud(restoredTrips);
    setModalConfig({ type: 'success', title: '변경을 실행 취소했습니다', message: '이전 상태로 복원했습니다.' });
    setShowCustomModal(true);
  };

  // --- TRIP CRUD ---
  const createNewTrip = (openAfterCreate = false) => {
    const today = formatLocalDate(new Date());
    setCreateTripData({ name: '', startDate: today, endDate: today, country: '' });
    setCreateTripError('');
    setOpenItineraryAfterCreate(openAfterCreate);
    setShowCreateTripModal(true);
  };

  const cancelCreateTrip = () => {
    setShowCreateTripModal(false);
    setCreateTripError('');
    setOpenItineraryAfterCreate(false);
  };

  const saveNewTrip = async () => {
    const { name, startDate, endDate, country } = createTripData;
    const trimmedName = name.trim();
    const shouldOpenItinerary = openItineraryAfterCreate;

    if (!trimmedName) {
      setCreateTripError('여행 이름을 입력해주세요.');
      return;
    }
    if (!startDate || !endDate) {
      setCreateTripError('여행 시작일과 종료일을 모두 선택해주세요.');
      return;
    }

    const dayCount = tripDayCount(startDate, endDate);
    if (!dayCount) {
      setCreateTripError('시작일은 종료일보다 늦을 수 없습니다.');
      return;
    }
    if (dayCount > 100) {
      setCreateTripError('여행 기간은 최대 100일까지 설정할 수 있습니다.');
      return;
    }

    const newId = getTimestamp().toString();
    const newTrip = {
      id: newId,
      name: trimmedName,
      country,
      startDate,
      endDate,
      itinerary: buildItineraryForDayCount([], dayCount),
      reserveItems: [],
      budgetSettings: { limitKRW: 1000000, travelCurrency: countryToCurrency[country] || 'USD' },
      expenses: [],
      settlementParticipants: [{ id: 'self', name: '나' }],
      checklist: getDefaultChecklist(),
      travelDetails: getTravelDetails({}),
      journalEntries: [],
      reminders: { enabled: false, minutesBefore: 30 },
      createdAt: getTimestamp(),
      updatedAt: getTimestamp()
    };

    const newTrips = [newTrip, ...(trips || [])];
    try {
      await syncTripsToCloud(newTrips, { requireLocalSave: true });
    } catch (error) {
      setCreateTripError(error.message);
      return;
    }
    setShowCreateTripModal(false);
    setCreateTripError('');
    setOpenItineraryAfterCreate(false);

    if (shouldOpenItinerary) {
      openItinerary(newId);
      setOnboardingStep(1);
      setShowOnboarding(true);
    }
  };

  const dismissOnboarding = () => {
    writeStoredJson(ONBOARDING_STORAGE_KEY, true);
    setShowOnboarding(false);
  };

  const handleOnboardingAction = () => {
    if (onboardingStep === 0) {
      createNewTrip(true);
      return;
    }
    if (onboardingStep === 1) {
      openItinerary();
      setShowOnboarding(false);
      setOnboardingStep(2);
      window.setTimeout(() => document.querySelector('.search-input')?.focus(), 120);
      return;
    }
    dismissOnboarding();
  };

  const exportTripBackupAsJson = async (trip = activeTrip) => {
    if (!trip) return;
    const owner = session?.user?.id ?? null;
    try {
      const rows = isReadOnlyTrip ? [] : await localTripMedia(owner, trip.id);
      if (restoreOwnerRef.current !== owner) return;
      const backup = portableTrip(isReadOnlyTrip ? publicSchedule(trip) : trip, rows);
      const blob = new Blob([JSON.stringify(backup)], { type: 'application/json' });
      if (blob.size > MAX_BACKUP_BYTES) throw new Error('첨부 파일을 포함한 백업은 최대 20 MiB까지 저장할 수 있어요.');
      const safeName = (trip.name || 'travel-plan').replace(/[^\w가-힣-]+/g, '_');
      saveBlobAsFile(blob, safeName + '-backup.json');
      setModalConfig({ type: 'success', title: '여행 데이터 백업 완료', message: isReadOnlyTrip ? '공유된 일정과 예비 장소만 백업했어요.' : '여행과 이 기기에 보관한 사진·예약 파일을 백업했어요.' });
    } catch (error) {
      setModalConfig({ type: 'error', title: '백업 실패', message: error.message });
    }
    setShowCustomModal(true);
  };

  const downloadTextFile = (fileName, content, type) => {
    const blob = new Blob([content], { type });
    saveBlobAsFile(blob, fileName);
  };

  const exportTripAsIcal = (trip = activeTrip) => {
    if (!trip) return;
    const events = (trip.itinerary || []).flatMap(day => (day.items || []).map(item => {
      const start = getIcsDateTime(trip.startDate || new Date().toISOString().slice(0, 10), day.day, item.time);
      const end = getIcsDateTime(trip.startDate || new Date().toISOString().slice(0, 10), day.day, item.time, 60);
      return [
        'BEGIN:VEVENT',
        `UID:${escapeIcsText(item.id || crypto.randomUUID())}@travelplaner`,
        `DTSTAMP:${getIcsDateTime(new Date().toISOString().slice(0, 10), 1, new Date().toTimeString().slice(0, 5))}Z`,
        `DTSTART:${start}`,
        `DTEND:${end}`,
        `SUMMARY:${escapeIcsText(item.displayName || item.name || '여행 일정')}`,
        `LOCATION:${escapeIcsText(item.loc || '')}`,
        `DESCRIPTION:${escapeIcsText([item.desc, item.reservationNumber ? `예약번호: ${item.reservationNumber}` : '', item.memo ? `메모: ${item.memo}` : '', item.reservationUrl ? `예약 링크: ${item.reservationUrl}` : ''].filter(Boolean).join('\n'))}`,
        'END:VEVENT'
      ].join('\r\n');
    }));
    const ical = ['BEGIN:VCALENDAR', 'VERSION:2.0', `PRODID:-//${BRAND_NAME_EN}//Itinerary//KO`, 'CALSCALE:GREGORIAN', ...events, 'END:VCALENDAR'].join('\r\n');
    downloadTextFile(`${(trip.name || 'travel-plan').replace(/[^\w가-힣-]+/g, '_')}.ics`, ical, 'text/calendar;charset=utf-8');
    setModalConfig({ type: 'success', title: '캘린더 내보내기 완료', message: 'Google Calendar, Apple 캘린더 등에서 열 수 있는 iCal 파일을 저장했습니다.' });
    setShowCustomModal(true);
  };

  const exportBudgetAsCsv = (trip = activeTrip) => {
    if (!trip) return;
    const header = ['일차', '날짜', '지출 내용', '카테고리', '메모', '금액', '통화', '결제 수단', '원화 환산', '소비 시간'].join(',');
    const rows = (trip.expenses || []).map(expense => [
      getExpenseDay(expense) === 0 ? ['여행 전 준비', getPreparationLabel(expense.preTripExpenseLabel)].filter(Boolean).join(' · ') : `${getExpenseDay(expense)}일차`,
      getExpenseDay(expense) === 0 ? '' : getActualDateForDay(trip.startDate, getExpenseDay(expense)),
      expense.desc,
      getExpenseCategoryLabel(expense.category),
      expense.memo || '',
      expense.amount,
      expense.currency || 'KRW',
      getPaymentMethodLabel(expense.paymentMethod),
      getExpenseAmountKRW(expense, trip.budgetSettings ?? {}),
      expense.time || ''
    ].map(value => `"${String(value ?? '').replace(/"/g, '""')}"`).join(','));
    downloadTextFile(`${(trip.name || 'travel-plan').replace(/[^\w가-힣-]+/g, '_')}-budget.csv`, `\uFEFF${[header, ...rows].join('\r\n')}`, 'text/csv;charset=utf-8');
    setModalConfig({ type: 'success', title: 'CSV 내보내기 완료', message: '예산 및 지출 내역을 CSV 파일로 저장했습니다.' });
    setShowCustomModal(true);
  };

  const duplicateTrip = (trip) => {
    if (!trip) return;
    const duplicateId = makeEntityId();
    const tripWithoutShare = removeShareMetadata(trip);
    const duplicate = {
      ...tripWithoutShare,
      id: duplicateId,
      name: (trip.name || "여행") + " 복사본",
      createdAt: getTimestamp(),
      updatedAt: getTimestamp(),
      itinerary: (trip.itinerary || []).map((day, dayIndex) => ({
        ...day,
        items: (day.items || []).map((item, itemIndex) => ({
          ...item,
          id: duplicateId + "-" + dayIndex + "-" + itemIndex
        }))
      })),
      reserveItems: (trip.reserveItems || []).map((item, itemIndex) => ({
        ...item,
        id: `${duplicateId}-reserve-${itemIndex}`
      }))
    };
    void syncTripsToCloud([duplicate, ...trips], {
      duplicate: { source: trip, target: duplicate }, onLocalSave: () => openItinerary(duplicateId)
    });
  };

  const handleUploadJson = () => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.json,application/json';
    const ownerID = session?.user?.id ?? null;
    input.onchange = async event => {
      const file = event.target.files?.[0];
      if (!file) return;
      const notify = (type, title, message) => {
        setModalConfig({ type, title, message });
        setShowCustomModal(true);
      };
      try {
        const { data, digest } = await readTripBackup(file);
        const receiptKey = 'tripplot_backup_import_' + (ownerID || 'guest') + '_' + digest;
        const restore = async () => {
          if (restoreOwnerRef.current !== ownerID) throw new Error('계정이 변경되었어요. 백업 파일을 다시 선택해주세요.');
          const latestTrips = readStoredJson(tripsKey, trips);
          const receiptID = readStoredJson(receiptKey, null);
          const clean = tripWithoutMedia(data);
          const comparable = trip => withSyncDisplayDefaults(tripWithoutMedia(trip));
          const decide = list => planTripRestore(comparable(clean), digest, list.map(comparable), receiptID);
          const plan = decide(latestTrips);
          const existing = plan.kind === 'existing';
          if (plan.kind === 'conflict' && !window.confirm('같은 ID의 여행이 있어요. 백업을 별도 여행으로 가져올까요?')) return;
          if (plan.kind === 'deleted' && !window.confirm('이전에 가져온 뒤 삭제한 여행이에요. 백업에서 복원할까요?')) return;
          const newId = plan.id ?? crypto.randomUUID();
          const startDate = data.startDate || formatLocalDate(new Date());
          const withItemID = item => ({ ...item, id: item.id ?? crypto.randomUUID() });
          const newTrip = existing ? latestTrips.find(trip => trip.id === newId) : withSyncDisplayDefaults({
            ...clean, id: newId,
            journalEntries: clean.journalEntries?.map((entry, index) => entry.id != null ? entry : { ...entry, id: 'journal-' + digest + '-' + index }),
            country: data.country ?? '', startDate, endDate: data.endDate || getEndDateForDayCount(startDate, data.itinerary.length),
            itinerary: data.itinerary.map((day, index) => ({ ...day, day: day.day || index + 1, items: day.items.map(withItemID) })),
            reserveItems: (data.reserveItems || []).map(withItemID), expenses: (data.expenses || []).map(withItemID),
            budgetSettings: data.budgetSettings ?? { limitKRW: 1000000, travelCurrency: 'USD' },
            createdAt: data.createdAt ?? Date.now()
          });
          const undoMedia = await persistBackupMedia(data, newTrip, ownerID, existing);
          let receiptWritten = false;
          let saved = false;
          try {
            if (restoreOwnerRef.current !== ownerID) throw new Error('계정이 변경되었어요.');
            const current = readStoredJson(tripsKey, trips);
            const fresh = decide(current);
            if (fresh.kind !== plan.kind || fresh.id !== plan.id || readStoredJson(receiptKey, null) !== receiptID ||
                (existing && JSON.stringify(current.find(trip => trip.id === newId)) !== JSON.stringify(newTrip)) ||
                (!existing && current.some(trip => trip.id === newId))) {
              throw new Error('여행이 변경되었어요. 백업 파일을 다시 선택해주세요.');
            }
            if (!writeStoredJson(receiptKey, newId)) throw new Error('백업 이력을 저장할 공간이 부족해요.');
            receiptWritten = true;
            if (!existing) await syncTripsToCloud([newTrip, ...current], { requireLocalSave: true, onLocalSave: () => { saved = true; } });
          } catch (error) {
            if (!saved) {
              if (receiptWritten) {
                if (receiptID == null) localStorage.removeItem(receiptKey);
                else writeStoredJson(receiptKey, receiptID);
              }
              await undoMedia();
            }
            throw error;
          }
          if (restoreOwnerRef.current !== ownerID || !readStoredJson(tripsKey, trips).some(trip => trip.id === newId)) return;
          setActiveTripId(newId);
          notify('success', existing ? '이미 보관한 여행' : '백업 복원 완료', newTrip.name + ' 여행을 선택했어요.');
        };
        if (navigator.locks) await navigator.locks.request('tripplot-backup-import', restore);
        else await restore();
      } catch (error) {
        if (restoreOwnerRef.current === ownerID) notify('error', '백업 복원 실패', error.message || '백업을 불러오지 못했어요.');
      }
    };
    input.click();
  };

  const handlePasteImport = () => {
    if (!pasteText.trim()) return;
    try {
      const data = parseImportedJsonText(pasteText);
      if (!data.name || !data.itinerary) {
        setModalConfig({ 
          type: 'error', 
          title: '가져오기 실패', 
          message: '올바른 형식의 여행 일정 JSON이 아닙니다. name과 itinerary 필드가 필요합니다.' 
        });
        setShowCustomModal(true);
        return;
      }

      const newId = Date.now().toString();
      const newTrip = {
        id: newId,
        name: data.name || "붙여넣은 여행",
        country: data.country || "",
        ...(Object.hasOwn(data, "lodgings") ? { lodgings: data.lodgings } : {}),
        startDate: data.startDate || new Date().toISOString().split('T')[0],
        endDate: data.endDate || new Date().toISOString().split('T')[0],
        itinerary: (data.itinerary || []).map((day, idx) => ({
          ...day,
          day: day.day || idx + 1,
          items: (day.items || []).map(item => ({
            ...item,
            id: item.id || Math.random().toString(36).substr(2, 9)
          }))
        })),
        reserveItems: (Array.isArray(data.reserveItems) ? data.reserveItems : []).map(item => ({
          ...item,
          id: item.id || Math.random().toString(36).substr(2, 9)
        })),
        budgetSettings: data.budgetSettings || { limitKRW: 1000000, travelCurrency: 'USD' },
        expenses: (data.expenses || []).map(exp => ({
          ...exp,
          id: exp.id || Math.random().toString(36).substr(2, 9),
          createdAt: exp.createdAt || Date.now(),
          category: exp.category || 'other',
          memo: exp.memo || ''
        })),
        settlementParticipants: normalizeSettlementParticipants(data.settlementParticipants),
        checklist: Array.isArray(data.checklist) ? data.checklist : getDefaultChecklist(),
        travelDetails: getTravelDetails(data),
        journalEntries: getJournalEntries(data),
        reminders: data.reminders || { enabled: false, minutesBefore: 30 },
        createdAt: Date.now()
      };

      const newTrips = [newTrip, ...trips];
      syncTripsToCloud(newTrips);
      setActiveTripId(newId);
      
      setShowPasteModal(false);
      setPasteText('');
      setModalConfig({ 
        type: 'success', 
        title: '가져오기 완료', 
        message: `'${newTrip.name}' 일정을 성공적으로 불러왔습니다.` 
      });
      setShowCustomModal(true);
    } catch {
      setModalConfig({ 
        type: 'error', 
        title: '형식 오류', 
        message: 'JSON 형식이 올바르지 않습니다. 복사한 텍스트를 다시 확인해주세요.' 
      });
      setShowCustomModal(true);
    }
  };

  const startRenameTrip = (trip) => {
    setEditingTripId(trip.id);
    setEditTripError('');
    setEditTripData({ 
      name: trip.name, 
      startDate: trip.startDate || "", 
      endDate: trip.endDate || "",
      country: trip.country || ""
    });
    setShowEditTripModal(true);
  };

  const cancelEditTrip = () => {
    setShowEditTripModal(false);
    setEditingTripId(null);
    setEditTripError('');
  };

  const saveRenameTrip = (id) => {
    const trimmedName = editTripData.name.trim();
    if (!trimmedName) {
      setEditTripError('여행 이름을 입력해주세요.');
      return;
    }

    {
      const { startDate, endDate, country } = editTripData;
      let newItinerary = null;
      let travelCurrency = null;
      
      const currentTrip = trips.find(trip => trip.id === id);
      if (country !== (currentTrip?.country || '') && countryToCurrency[country]) {
        travelCurrency = countryToCurrency[country];
      }
      
      if (startDate && endDate) {
        const days = tripDayCount(startDate, endDate);
        if (!days) {
          setEditTripError('시작일은 종료일보다 늦을 수 없습니다.');
          return;
        }
        if (days > 100) {
          setEditTripError('여행 기간은 최대 100일까지 설정할 수 있습니다.');
          return;
        }
        newItinerary = buildItineraryForDayCount(currentTrip?.itinerary, days);
      }

      const currentItinerary = currentTrip?.itinerary || [];
      const removedTrailingItems = newItinerary && newItinerary.length < currentItinerary.length
        ? currentItinerary
          .slice(newItinerary.length)
          .flatMap(dayPlan => dayPlan?.items || [])
        : [];

      if (removedTrailingItems.length > 0) {
        setEditTripError('마지막 일차에 일정이 남아 있습니다. 해당 일정을 예비 목록으로 이동하거나 삭제한 뒤 여행 기간을 줄여주세요.');
        return;
      }

      const nextTrips = (trips || []).map(t => {
        if (t.id === id) {
          const tripToUpdate = { ...t, name: trimmedName, startDate, endDate, country };
          if (newItinerary) {
             tripToUpdate.itinerary = buildItineraryForDayCount(t.itinerary, newItinerary.length);
          }
          if (travelCurrency) {
            tripToUpdate.budgetSettings = { ...t.budgetSettings, travelCurrency };
          }
          return tripToUpdate;
        }
        return t;
      });
      
      void syncTripsToCloud(nextTrips, { onLocalSave: cancelEditTrip });
    }
  };

  const handleInlineDelete = (e, id, deleteAction) => {
    e.stopPropagation();
    if (confirmDeleteId === id) {
      deleteAction();
      setConfirmDeleteId(null);
    } else {
      setConfirmDeleteId(id);
      setTimeout(() => {
        setConfirmDeleteId((current) => current === id ? null : current);
      }, 3000);
    }
  };

  const deleteTrip = async (id) => {
    const tripToDelete = (trips || []).find(trip => trip.id === id);
    if (!tripToDelete) return;
    const ownsLink = Boolean(tripToDelete.sharedId && tripToDelete.sharedManagementToken);
    let remaining;
    try {
      const latest = readDeviceTrips(trips);
      if (!canRemoveTrip(latest, tripToDelete)) {
        setTrips(latest);
        throw new Error('다른 탭에서 여행이 변경되었습니다. 최신 내용을 확인한 뒤 삭제해 주세요.');
      }
      if (ownsLink) await revokeLink(tripToDelete, requestSharedTripApi, session?.access_token);
      const proposed = trips.filter(item => item.id !== id);
      await syncTripsToCloud(proposed, {
        requireLocalSave: true,
        prepare: stored => {
          const merged = mergeTripEdits(trips, proposed, stored, session?.user?.id ?? null);
          // A concurrent edit during revocation is kept locally, with the old link removed.
          if (ownsLink) merged.trips = detachLink(merged.trips, tripToDelete);
          remaining = merged.trips;
          return merged;
        }
      });
    } catch (error) {
      setModalConfig({ type: 'error', title: '여행 삭제 실패', message: error.message || '여행을 삭제할 수 없어요.' });
      setShowCustomModal(true);
      return;
    }
    if (remaining.some(item => item.id === id)) return;
    if (activeTripId === id) {
      const nextActiveTripId = remaining[0]?.id ?? null;
      setActiveTripId(nextActiveTripId);
      setIsMobileHeaderHidden(false);
      setMobileRootTab('trips');
      setViewMode('trips');
      updateTabSnapshot('trips', { viewMode: 'trips', activeTripId: nextActiveTripId });
    }
  };

  const moveTrip = async (id, direction) => {
    const index = (trips || []).findIndex(t => t.id === id);
    if (index === -1) return;
    if (direction === 'up' && index === 0) return;
    if (direction === 'down' && index === (trips || []).length - 1) return;

    const newTrips = [...(trips || [])];
    const targetIndex = direction === 'up' ? index - 1 : index + 1;
    [newTrips[index], newTrips[targetIndex]] = [newTrips[targetIndex], newTrips[index]];
    
    await syncTripsToCloud(newTrips);
  };


  const appendItineraryPlace = (trip, place, day, fields) => {
    if (!trip || isReadOnlyTrip) return false;
    const item = {
      ...place,
      ...fields,
      id: makeEntityId(),
      displayName: fields.displayName?.trim() || place.displayName?.trim() || place.name || '장소 이름 정보 없음'
    };
    if (day === 'reserve') {
      delete item.routeOrderFixed;
      item.time ??= '';
      updateTrip(trip.id, { reserveItems: [...(trip.reserveItems || []), item] });
      return true;
    }

    const dayNumber = parseDay(day);
    if (!dayNumber) return false;
    const dayPlan = (trip.itinerary || []).find(plan => parseDay(plan.day) === dayNumber);
    if (!dayPlan) return false;
    const dayItems = dayPlan.items || [];
    if (item.time === undefined) {
      const lastTime = dayItems.findLast(candidate => /^\d{2}:\d{2}$/.test(candidate.time))?.time;
      const [hours, minutes] = lastTime ? lastTime.split(':').map(Number) : [7, 30];
      const nextMinutes = (hours * 60 + minutes + 90) % (24 * 60);
      item.time = [Math.floor(nextMinutes / 60), nextMinutes % 60].map(value => String(value).padStart(2, '0')).join(':');
    }

    updateTrip(trip.id, { itinerary: trip.itinerary.map(plan => plan === dayPlan
      ? { ...plan, items: sortDayItems(plan, [...dayItems, item]) }
      : plan) });
    return true;
  };

  const addToItinerary = (place) => {
    const itineraryPlace = withItineraryIcon(place, itineraryEmoji || place.emoji || '📍');
    delete itineraryPlace.routeOrderFixed;
    if (!appendItineraryPlace(activeTrip, itineraryPlace, activeDay, {
      displayName: itineraryDisplayName, time: itineraryTime || undefined
    })) return;
    setItineraryTime('');
    setItineraryDisplayName('');
    openItinerary();
  };

  const startSchedulingSavedPlace = (place, preview) => {
    const trip = trips.find(candidate => candidate.id === activeTripId) || tripGroups[0]?.trips[0];
    if (!trip || isReadOnlyTrip) return;
    const days = trip.itinerary || [];
    const day = days.some(plan => parseDay(plan.day) === activeDay) ? activeDay : parseDay(days[0]?.day) || 'reserve';
    setSavedScheduleDraft({ tripId: trip.id, originalPlace: place, preview, day, time: day === 'reserve' ? '' : '09:00',
      displayName: '', routeOrderFixed: false, reservationNumber: '', reservationUrl: '', menuURL: '', memo: '' });
  };

  const moveReserveItem = (itemId, direction) => {
    const itemIndex = reserveItems.findIndex(item => item.id === itemId);
    if (itemIndex === -1) return;
    const targetIndex = direction === 'up' ? itemIndex - 1 : itemIndex + 1;
    if (targetIndex < 0 || targetIndex >= reserveItems.length) return;

    const nextReserveItems = [...reserveItems];
    [nextReserveItems[itemIndex], nextReserveItems[targetIndex]] = [nextReserveItems[targetIndex], nextReserveItems[itemIndex]];
    updateActiveTrip({ reserveItems: nextReserveItems });
  };

  const moveReserveItemToDay = (itemId, dayNumber) => {
    const targetDay = parseDay(dayNumber);
    if (!targetDay) return;

    const reserveItem = reserveItems.find(item => item.id === itemId);
    if (!reserveItem) return;

    const nextItinerary = (itinerary || []).map(dayPlan => {
      if (parseDay(dayPlan.day) !== targetDay) return dayPlan;
      const items = sortDayItems(dayPlan, [...(dayPlan.items || []), { ...reserveItem, time: reserveItem.time || '09:00' }]);
      return { ...dayPlan, items };
    });

    if (!nextItinerary.some(dayPlan => parseDay(dayPlan.day) === targetDay)) return;
    updateActiveTrip({
      itinerary: nextItinerary,
      reserveItems: reserveItems.filter(item => item.id !== itemId)
    });
    setActiveDay(targetDay);
  };

  const removeReserveItem = (itemId) => {
    updateActiveTrip({ reserveItems: reserveItems.filter(item => item.id !== itemId) });
  };

  const expenseFields = (input, original) => {
    const amount = Number(input.amount);
    const currency = input.currency || budgetSettings.travelCurrency || 'KRW';
    const conversion = resolveExpenseConversion(input, original, exchangeRates, budgetSettings);
    const sameAmount = original && Number(original.amount) === amount && (original.currency || 'KRW') === currency;
    const keepsRecordedConversion = sameAmount && (!input.conversionMode || input.conversionMode === 'recorded');
    const rateDate = currency !== 'KRW' && conversion.exchangeRateMode === 'auto' && conversion.exchangeRate
      ? budgetSettings.exchangeRates?.[currency]?.krwPerUnit > 0 || budgetSettings.manualRates?.[currency] > 0
        ? budgetSettings.exchangeRateReferenceDate || ''
        : exchangeRateInfo.date
      : '';
    const day = getExpenseDay(input);
    const split = normalizeExpenseParticipants(input, settlementParticipants);
    return {
      desc: input.desc.trim(), amount, currency, ...conversion,
      paymentMethod: input.paymentMethod, category: input.category || 'other',
      memo: (input.memo || '').trim(), day, time: input.time || '',
      preTripExpenseLabel: day === 0 ? getPreparationLabel(input.preparationLabel) || null : null,
      ...(!keepsRecordedConversion && { exchangeRateReferenceDate: rateDate }),
      ...split, ...(input.participantIdsExplicit === true && { participantIdsExplicit: true })
    };
  };

  const isValidExpense = (input, original) => {
    const amount = Number(input?.amount);
    const knownPayment = PAYMENT_METHODS.some(method => method.value === input?.paymentMethod);
    return Boolean(activeTripId && !isReadOnlyTrip && input?.desc.trim() && Number.isFinite(amount) &&
      amount > 0 && resolveExpenseConversion(input, original, exchangeRates, budgetSettings) &&
      (knownPayment || (original && input.paymentMethod === (original.paymentMethod || ''))));
  };

  const addExpense = () => {
    if (!isValidExpense(expenseInput)) return;
    saveExpenses([...expenses, { id: makeEntityId(), ...expenseFields(expenseInput) }]);
    setExpenseInput(current => ({ ...current, desc: '', amount: '', memo: '', time: getCurrentTimeInputValue(), conversionMode: 'auto', manualAmountKRW: '', manualExchangeRate: '' }));
    setAddingExpense(false);
  };

  const startEditingExpense = (expense) => {
    if (isReadOnlyTrip) return;
    const split = normalizeExpenseParticipants(expense, settlementParticipants);
    setEditingExpenseId(expense.id);
    setExpenseEditInput({
      desc: expense.desc || '',
      amount: String(expense.amount ?? ''),
      currency: expense.currency || 'KRW',
      paymentMethod: expense.paymentMethod || '',
      category: expense.category === 'stay' ? 'lodging' : expense.category || 'other',
      memo: expense.memo || '',
      day: getExpenseDay(expense),
      time: expense.time || '',
      preparationLabel: expense.preTripExpenseLabel || '',
      ...split, participantIdsExplicit: expense.participantIdsExplicit === true
    });
  };

  const cancelEditingExpense = () => {
    setEditingExpenseId(null);
    setExpenseEditInput(null);
  };

  const saveExpenseEdit = () => {
    if (!editingExpense || !isValidExpense(expenseEditInput, editingExpense)) return;
    const nextFields = expenseFields(expenseEditInput, editingExpense);
    saveExpenses(expenses.map(expense => expense.id === editingExpenseId ? { ...expense, ...nextFields } : expense));
    cancelEditingExpense();
  };

  const moveExpense = (id, direction) => {
    const targetExpense = expenses.find(expense => expense.id === id);
    if (!targetExpense) return;

    const sameDayIndices = expenses
      .map((expense, index) => getExpenseDay(expense) === getExpenseDay(targetExpense) ? index : -1)
      .filter(index => index !== -1);
    const currentPosition = sameDayIndices.indexOf(expenses.findIndex(expense => expense.id === id));
    const targetPosition = currentPosition + direction;
    if (currentPosition === -1 || targetPosition < 0 || targetPosition >= sameDayIndices.length) return;

    const nextExpenses = [...expenses];
    const currentIndex = sameDayIndices[currentPosition];
    const targetIndex = sameDayIndices[targetPosition];
    [nextExpenses[currentIndex], nextExpenses[targetIndex]] = [nextExpenses[targetIndex], nextExpenses[currentIndex]];
    saveExpenses(nextExpenses);
  };

  const deleteExpense = (id) => {
    saveExpenses(expenses.filter(e => e.id !== id));
    if (editingExpenseId === id) cancelEditingExpense();
  };

  const selectedFavorite = findSavedPlace(favorites, selectedPlace, activeTripId);

  const toggleFavorite = (place) => {
    if (!place) return;
    const addressGrouping = getPlaceAddressGrouping(place.addressComponents || place.address_components);
    const favoritePlace = {
      ...place,
      country: place.country || addressGrouping.country || getCountryFromAddress(place.loc),
      region: normalizeRegionLabel(place.region) || addressGrouping.region || getRegionFromAddress(place.loc, place.country || addressGrouping.country)
    };
    saveFavorites(toggleSavedPlace(favorites, favoritePlace, makeEntityId, activeTripId));
  };

  const itineraryPlaceLabel = item => getItineraryPlaceLabel(item, resolvedItineraryNames?.get(getItineraryNameLookupID(item)));
  const renderItineraryPlaceName = item => {
    const lookupID = getItineraryNameLookupID(item);
    return <ItineraryPlaceName name={itineraryPlaceLabel(item)} lookupID={lookupID}
      resolved={resolvedItineraryNames?.get(lookupID)} maps={window.google?.maps} onResolve={rememberItineraryPlaceName} />;
  };

  const focusItineraryPlace = (position) => {
    setSelectedPlace(null);
    runOrQueueMapCameraAction(mapRef, pendingMapCameraActionRef, (activeMap) => {
      activeMap.panTo(position);
      activeMap.setZoom(16);
    });
    if (windowSize.width < 768 && sheetMode === 'full') setSheetMode('half');
  };

  const navigateToItineraryPlace = (item, position, address, placeID) => {
    const name = itineraryPlaceLabel(item);
    const isKorea = activeTrip?.country === '대한민국'
      || ['대한민국', '강원', '경기', '서울', '인천', '부산', '대구', '광주', '대전', '울산', '세종', '충북', '충남', '전북', '전남', '경북', '경남', '제주']
        .some(region => address.includes(region));
    const isIOS = /iPhone|iPad|iPod/i.test(navigator.userAgent);
    const isAndroid = /Android/i.test(navigator.userAgent);

    if (position && isKorea) {
      const { lat, lng } = position;
      const destinationName = encodeURIComponent(name);
      const webURL = `https://map.naver.com/index.nhn?elng=${lng}&elat=${lat}&etext=${destinationName}&menu=route&pathType=1`;
      if (isIOS) {
        window.location.href = `nmap://route/pubtrans?dlat=${lat}&dlng=${lng}&dname=${destinationName}&appname=worldpro`;
        setTimeout(() => { window.open(webURL, '_blank'); }, 1500);
      } else if (isAndroid) {
        window.location.href = `intent://route/pubtrans?dlat=${lat}&dlng=${lng}&dname=${destinationName}&appname=worldpro#Intent;scheme=nmap;action=android.intent.action.VIEW;category=android.intent.category.BROWSABLE;package=com.nhn.android.nmap;end`;
      } else {
        window.open(webURL, '_blank');
      }
      return;
    }

    const url = new URL('https://www.google.com/maps/dir/');
    url.searchParams.set('api', '1');
    url.searchParams.set('destination', position ? `${position.lat},${position.lng}` : address || name);
    if (placeID) url.searchParams.set('destination_place_id', placeID);
    if (isIOS && position) {
      window.location.href = `comgooglemaps://?daddr=${position.lat},${position.lng}&directionsmode=walking`;
      setTimeout(() => { window.open(url.href, '_blank'); }, 500);
    } else {
      window.open(url.href, '_blank');
    }
  };

  const renderItineraryRow = (item, index, itemCount, day) => {
    const isReserve = day === 'reserve';
    const moveWithinList = direction => isReserve ? moveReserveItem(item.id, direction) : moveItineraryItem(day, item.id, direction);
    const deleteItem = () => isReserve ? removeReserveItem(item.id) : removeFromItinerary(day, item.id);
    const name = itineraryPlaceLabel(item);
    const position = getPoint(item);
    const placeID = getGooglePlaceID(item);
    const address = String(item.loc || item.address || '').trim();
    const showAddress = address && address.toLowerCase() !== name.toLowerCase();
    const time = item.time || '미정';
    const emoji = item.emoji || ITINERARY_ICON_OPTIONS.find(option => option.category === getItineraryItemCategory(item))?.emoji || '📍';
    const routeFixed = !isReserve && isRouteOrderFixed(item);
    const reservationURL = getSafeExternalUrl(item.reservationUrl);
    return (
      <div className={isReserve ? 'itinerary-item-card reserve-item-card' : 'itinerary-item-card'} key={item.id}>
        <div className="itinerary-item-order">
          {!isReserve && isBulkMoveMode && <input className="itinerary-bulk-checkbox" type="checkbox"
            checked={selectedItineraryItems.includes(item.id)}
            onChange={() => toggleItineraryItemSelection(item.id)}
            aria-label={`${name} 선택`} />}
          <span className="itinerary-item-number" aria-label={`${index + 1}번째 ${isReserve ? '예비 장소' : '일정'}`}>{index + 1}</span>
        </div>
        <span className={`itinerary-item-time${item.time ? '' : ' is-unscheduled'}`}
          aria-label={`${name} 도착 시간 ${time}`}>{time}</span>
        <div className="itinerary-item-place">
          <span className="itinerary-item-icon" aria-hidden="true">{emoji}</span>
          <div className="itinerary-item-place-text">
            <h4 className="itinerary-item-title" title={name}>
              {routeFixed && <Lock size={12} className="itinerary-item-lock" aria-label="거리순 정렬에서 고정됨" />}
              {position ? (
                <button type="button" className="itinerary-item-focus" aria-label={`${name} 지도에서 보기`}
                  onClick={() => focusItineraryPlace(position)}>{renderItineraryPlaceName(item)}</button>
              ) : renderItineraryPlaceName(item)}
            </h4>
            {showAddress && <p className="itinerary-item-address" title={address}>{address}</p>}
            {!isReserve && (item.reservationNumber || item.memo || reservationURL) && <div className="itinerary-item-notes">
              {item.reservationNumber && <span title={`예약 ${item.reservationNumber}`}>예약 {item.reservationNumber}</span>}
              {item.memo && <span title={item.memo}>{item.memo}</span>}
              {reservationURL && <a href={reservationURL} target="_blank" rel="noreferrer">예약 링크</a>}
            </div>}
          </div>
        </div>
        <div className="itinerary-row-actions">
          <PlaceBusinessDetails iconOnly place={item} name={name}
            visitDate={isReserve ? undefined : tripDayDate(activeTrip?.startDate, parseDay(day))} />
          {(!isReserve || !isReadOnlyTrip) && <ItineraryRowMenu name={name}
            mediaOwner={!isReadOnlyTrip ? { account: session?.user?.id, trip: activeTrip.id, owner: item.id } : undefined}
            onEdit={!isReserve && !isReadOnlyTrip ? () => startEditingItineraryItem(day, item) : undefined}
            onMoveUp={index > 0 && !isReadOnlyTrip ? () => moveWithinList('up') : undefined}
            onMoveDown={index < itemCount - 1 && !isReadOnlyTrip ? () => moveWithinList('down') : undefined}
            dayMove={isReserve ? { days: itineraryDayNumbers, move: target => moveReserveItemToDay(item.id, target) } : undefined}
            onNavigate={!isReserve && (position || placeID || address || item.name || item.displayName)
              ? () => navigateToItineraryPlace(item, position, address, placeID) : undefined}
            onDelete={isReadOnlyTrip ? undefined : deleteItem} />}
        </div>
      </div>
    );
  };

  const startEditingItineraryItem = (dayNumber, item) => {
    const day = parseDay(dayNumber);
    setEditingTimeItem({
      sourceDay: day,
      day,
      id: item.id,
      time: item.time || '',
      displayName: getItineraryDisplayName(item),
      originalPlace: item,
      reservationNumber: typeof item.reservationNumber === 'string' ? item.reservationNumber : '',
      reservationUrl: typeof item.reservationUrl === 'string' ? item.reservationUrl : '',
      menuURL: typeof item.menuURL === 'string' ? item.menuURL : '',
      memo: typeof item.memo === 'string' ? item.memo : '',
      routeOrderFixed: isRouteOrderFixed(item),
    });
  };


  const updateItineraryItem = (dayNumber, itemId, updates, onLocalSave) => {
    const sourceDayNum = parseDay(dayNumber);
    const destinationIsReserve = updates.day === 'reserve';
    const destinationDayNum = destinationIsReserve ? null : parseDay(updates.day ?? dayNumber);
    const itemUpdates = { ...updates };
    delete itemUpdates.day;

    const nextTrips = (trips || []).map(t => {
      if (t.id !== activeTripId) return t;
      const sourceDay = (t.itinerary || []).find(day => parseDay(day.day) === sourceDayNum);
      const sourceItem = sourceDay?.items?.find(item => item.id === itemId);
      if (!sourceItem) return t;
      const updatedItem = { ...sourceItem, ...itemUpdates };
      const timeChanged = (sourceItem.time ?? '') !== (updatedItem.time ?? '');
      if (itemUpdates.routeOrderFixed === false) delete updatedItem.routeOrderFixed;
      const newItin = (t.itinerary || []).map(day => {
        const dayNum = parseDay(day.day);
        if (destinationIsReserve && dayNum === sourceDayNum) {
          return { ...day, items: day.items.filter(item => item.id !== itemId) };
        }
        if (dayNum === sourceDayNum && dayNum === destinationDayNum) {
          return applyEditedDayItems(day, day.items.map(item => item.id === itemId ? updatedItem : item), { timeChanged });
        }
        if (dayNum === sourceDayNum) {
          return { ...day, items: day.items.filter(item => item.id !== itemId) };
        }
        if (dayNum === destinationDayNum) {
          return applyEditedDayItems(day, [...day.items, updatedItem], { timeChanged });
        }
        return day;
      });
      return destinationIsReserve
        ? { ...t, itinerary: newItin, reserveItems: [...(t.reserveItems || []), updatedItem] }
        : { ...t, itinerary: newItin };
    });
    rememberTripForUndo((trips || []).find(trip => trip.id === activeTripId));
    void syncTripsToCloud(nextTrips, { onLocalSave });
  };

  const moveItineraryItem = (dayNumber, itemId, direction) => {
    const targetDayNum = parseDay(dayNumber);

    const nextTrips = (trips || []).map(t => {
      if (t.id === activeTripId) {
        const newItin = (t.itinerary || []).map(day => {
          if (parseDay(day.day) === targetDayNum) {
            return moveDayItem(day, itemId, direction);
          }
          return day;
        });
        return { ...t, itinerary: newItin };
      }
      return t;
    });
    rememberTripForUndo((trips || []).find(trip => trip.id === activeTripId));
    syncTripsToCloud(nextTrips);
  };

  const toggleItineraryItemSelection = (itemId) => {
    setSelectedItineraryItems(previous => previous.includes(itemId)
      ? previous.filter(id => id !== itemId)
      : [...previous, itemId]);
  };

  const moveSelectedItineraryItems = () => {
    const moveToReserve = bulkMoveTargetDay === 'reserve';
    const targetDay = moveToReserve ? null : parseDay(bulkMoveTargetDay);
    if ((!moveToReserve && !targetDay) || selectedItineraryItems.length === 0) return;
    const currentTrip = (trips || []).find(trip => trip.id === activeTripId);
    if (!currentTrip) return;
    const selected = new Set(selectedItineraryItems);
    const movingItems = [];
    const itineraryWithoutSelected = (currentTrip.itinerary || []).map(dayPlan => {
      const remaining = [];
      (dayPlan.items || []).forEach(item => {
        if (selected.has(item.id)) movingItems.push(item);
        else remaining.push(item);
      });
      return { ...dayPlan, items: remaining };
    });
    const nextItinerary = moveToReserve
      ? itineraryWithoutSelected
      : itineraryWithoutSelected.map(dayPlan => parseDay(dayPlan.day) === targetDay
      ? {
        ...dayPlan,
        items: sortDayItems(dayPlan, [...dayPlan.items, ...movingItems], { missingTime: '23:59' })
      }
      : dayPlan);
    if (movingItems.length === 0) return;
    rememberTripForUndo(currentTrip);
    syncTripsToCloud((trips || []).map(trip => trip.id === activeTripId
      ? {
        ...trip,
        itinerary: nextItinerary,
        ...(moveToReserve ? { reserveItems: [...(trip.reserveItems || []), ...movingItems] } : {})
      }
      : trip));
    setSelectedItineraryItems([]);
    setIsBulkMoveMode(false);
    setActiveDay(moveToReserve ? 'reserve' : targetDay);
  };

  const updateChecklist = (nextChecklist) => {
    return updateActiveTrip({ checklist: nextChecklist });
  };

  const toggleChecklistItem = (itemId, checked) => {
    const checklist = Array.isArray(activeTrip?.checklist) ? activeTrip.checklist : getDefaultChecklist();
    return updateChecklist(checklist.map(item => item.id === itemId ? { ...item, checked } : item));
  };

  const addChecklistItem = () => {
    const label = checklistDraft.trim();
    if (!label) return;
    const checklist = Array.isArray(activeTrip?.checklist) ? activeTrip.checklist : getDefaultChecklist();
    updateChecklist([...checklist, { id: makeEntityId(), label, checked: false }]);
    setChecklistDraft('');
  };

  const removeFromItinerary = (dayNumber, itemId) => {
    const targetDayNum = parseDay(dayNumber);

    const newItinerary = (itinerary || []).map(day => {
      if (parseDay(day.day) === targetDayNum) {
        return { ...day, items: day.items.filter(i => i.id !== itemId) };
      }
      return day;
    });
    saveItinerary(newItinerary);
  };

  const requestPlaceSuggestions = async (value) => {
    const query = value.trim();
    const requestId = ++suggestionRequestRef.current;
    if (query.length < 2 || !window.google?.maps) {
      setPlaceSuggestions([]);
      return;
    }

    try {
      const placesLibrary = window.google.maps.places?.AutocompleteSuggestion
        ? window.google.maps.places
        : await window.google.maps.importLibrary?.('places');
      const AutocompleteSuggestion = placesLibrary?.AutocompleteSuggestion;
      if (!AutocompleteSuggestion) {
        setPlaceSuggestions([]);
        return;
      }
      if (!autocompleteSessionTokenRef.current && placesLibrary.AutocompleteSessionToken) {
        autocompleteSessionTokenRef.current = new placesLibrary.AutocompleteSessionToken();
      }
      const response = await AutocompleteSuggestion.fetchAutocompleteSuggestions({
        input: query,
        sessionToken: autocompleteSessionTokenRef.current || undefined
      });
      if (requestId !== suggestionRequestRef.current) return;
      setPlaceSuggestions((response?.suggestions || []).filter(item => item?.placePrediction).slice(0, 6));
    } catch (error) {
      if (requestId === suggestionRequestRef.current) setPlaceSuggestions([]);
      console.warn('장소 자동완성 제안을 불러오지 못했습니다.', error);
    }
  };

  const selectPlaceSuggestion = async (suggestion) => {
    const prediction = suggestion?.placePrediction;
    if (!prediction) return;

    try {
      const place = prediction.toPlace();
      await place.fetchFields({ fields: ['formattedAddress', 'location', 'viewport', 'addressComponents'] });
      const location = place.location;
      if (!location) return;

      const name = getFormattableText(prediction.mainText) || getFormattableText(prediction.text) || '선택한 장소';
      const address = getFormattableText(place.formattedAddress) || getFormattableText(prediction.secondaryText) || '';
      const addressGrouping = getPlaceAddressGrouping(place.addressComponents);
      const newPlace = {
        name,
        lat: location.lat(),
        lng: location.lng(),
        loc: address,
        desc: address,
        country: addressGrouping.country,
        region: addressGrouping.region,
        googlePlaceId: prediction.placeId,
        emoji: '📍',
        type: 'search'
      };

      setSearchResult(newPlace);
      setSelectedPlace(newPlace);
      if (onboardingStep === 2) setShowOnboarding(true);
      setSearchInput(name);
      setSearchQuery(address || name);
      setPlaceSuggestions([]);
      autocompleteSessionTokenRef.current = null;

      runOrQueueMapCameraAction(mapRef, pendingMapCameraActionRef, (activeMap) => {
        if (place.viewport) {
          activeMap.fitBounds(place.viewport);
        } else {
          activeMap.panTo(location);
          activeMap.setZoom(18);
        }
      });
    } catch (error) {
      console.warn('선택한 장소 정보를 불러오지 못했습니다.', error);
    }
  };

  const handleSearchSubmit = () => {
    const query = searchInput.trim() || searchQuery.trim();
    if (!query) {
      setSearchInput('');
      setSearchQuery('');
      setSearchResult(null);
      setSelectedPlace(null);
      return;
    }
    if (!window.google?.maps) return;

    const geocoder = new window.google.maps.Geocoder();
    geocoder.geocode({ address: query }, (results, status) => {
      const result = results?.[0];
      if (status !== 'OK' || !result?.geometry?.location) {
        setModalConfig({ type: 'error', title: '검색 결과 없음', message: '주소나 장소명을 다시 확인해 주세요.' });
        setShowCustomModal(true);
        return;
      }
      const location = result.geometry.location;
      const addressGrouping = getPlaceAddressGrouping(result.address_components);
      const newPlace = {
        name: result.formatted_address || query,
        lat: location.lat(),
        lng: location.lng(),
        loc: result.formatted_address || query,
        desc: result.formatted_address || query,
        country: addressGrouping.country,
        region: addressGrouping.region,
        emoji: '📍',
        googlePlaceId: getGooglePlaceID(result),
        type: 'geocoded-search'
      };
      setSearchResult(newPlace);
      setSelectedPlace(newPlace);
      if (onboardingStep === 2) setShowOnboarding(true);
      setSearchInput(newPlace.name);
      runOrQueueMapCameraAction(mapRef, pendingMapCameraActionRef, (activeMap) => {
        activeMap.panTo({ lat: newPlace.lat, lng: newPlace.lng });
        activeMap.setZoom(16);
      });
    });
  };

  const fetchPlaceDetails = (placeId) => {
    if (!map || !window.google) return;
    const service = new window.google.maps.places.PlacesService(map);
    service.getDetails(
      { placeId, fields: ['name', 'geometry', 'formatted_address', 'address_components'] },
      (place, status) => {
        if (status === window.google.maps.places.PlacesServiceStatus.OK && place.geometry && place.geometry.location) {
          const addressGrouping = getPlaceAddressGrouping(place.address_components);
          const newPlace = {
            name: place.name,
            lat: place.geometry.location.lat(),
            lng: place.geometry.location.lng(),
            loc: place.formatted_address || 'Selected from Map',
            desc: place.formatted_address || 'Selected from Map',
            country: addressGrouping.country,
            region: addressGrouping.region,
            googlePlaceId: placeId,
            emoji: '📍',
            type: 'poi'
          };
          setSearchResult(newPlace);
          setSelectedPlace(newPlace);
          if (onboardingStep === 2) setShowOnboarding(true);
          setSearchInput(newPlace.name || '');
        }
      }
    );
  };

  const onMapClick = (e) => {
    if (pinPlacementEnabled && viewMode === 'itinerary' && activeTrip && !isReadOnlyTrip && e.latLng) {
      e.stop?.();
      const position = getPlaceCoordinates(e.latLng.lat(), e.latLng.lng());
      if (!position) return;
      const place = { name: '지도에 놓은 핀', ...position, emoji: '📍', type: 'pin' };
      setPinPlacementEnabled(false);
      setSearchResult(place);
      setSelectedPlace(place);
      return;
    }
    if (e.placeId) {
      e.stop(); // Prevent the default Google Maps InfoWindow from opening
      fetchPlaceDetails(e.placeId);
    } else {
      setSelectedPlace(null);
    }
  };

  const totalSpots = (itinerary || []).reduce((acc, day) => acc + (day.items || []).length, 0);
  const unconvertedExpenses = expenses.filter(expense => getExpenseAmountKRW(expense) === null).length;
  const expenseConversionNotice = unconvertedExpenses > 0 ? `환율 미확인 ${unconvertedExpenses}건은 원화 합계와 함께 정산에서 제외돼요.` : '';
  const totalSpentKRW = (expenses || []).reduce((acc, curr) => acc + (getExpenseAmountKRW(curr) ?? 0), 0);
  const expenseTotalsByCurrency = useMemo(() => (expenses || []).reduce((totals, expense) => {
    const currency = expense.currency || 'KRW';
    const amount = Number(expense.amount) || 0;
    totals[currency] = (totals[currency] || 0) + amount;
    return totals;
  }, {}), [expenses]);
  // getExpenseAmountKRW is intentionally scoped to the active trip's settings.
  /* eslint-disable react-hooks/exhaustive-deps */
  const expenseKRWTotalsByCurrency = useMemo(() => (expenses || []).reduce((totals, expense) => {
    const currency = expense.currency || 'KRW';
    const amountKRW = getExpenseAmountKRW(expense) ?? 0;
    totals[currency] = (totals[currency] || 0) + amountKRW;
    return totals;
  }, {}), [expenses, exchangeRates, budgetSettings]);
  /* eslint-enable react-hooks/exhaustive-deps */
  const cashSpentByCurrency = useMemo(() => (expenses || []).reduce((totals, expense) => {
    if (expense.paymentMethod !== 'cash') return totals;
    const currency = expense.currency || 'KRW';
    const amount = Number(expense.amount) || 0;
    totals[currency] = (totals[currency] || 0) + amount;
    return totals;
  }, {}), [expenses]);
  const krwSpent = expenseTotalsByCurrency.KRW || 0;
  const localCurrencyTotals = Object.entries(expenseTotalsByCurrency)
    .filter(([currency]) => currency !== 'KRW')
    .sort(([first], [second]) => first.localeCompare(second));
  const defaultCashCurrency = SUPPORTED_CURRENCY_CODES.includes(budgetSettings.travelCurrency)
    ? budgetSettings.travelCurrency
    : 'KRW';
  const cashCurrencyChoices = Array.from(new Set([
    defaultCashCurrency,
    ...(favoriteCurrencies || [])
  ].filter(currency => SUPPORTED_CURRENCY_CODES.includes(currency))));
  const cashLedgerCurrency = cashCurrencyChoices.includes(budgetSettings.cashLedgerCurrency)
    ? budgetSettings.cashLedgerCurrency
    : defaultCashCurrency;
  const cashLedgers = budgetSettings.cashLedgers || {};
  const allCashWallets = getCashWalletsFromSettings(budgetSettings);
  const cashWallets = allCashWallets
    .filter(wallet => cashCurrencyChoices.includes(wallet.currency));
  const preferredCashWallet = cashWallets.find(wallet => wallet.id === cashWalletId)
    || cashWallets.find(wallet => wallet.currency === cashLedgerCurrency)
    || cashWallets[0];
  const cashLedger = preferredCashWallet || cashLedgers[cashLedgerCurrency] || {};
  const activeCashWalletId = preferredCashWallet?.id || null;
  const cashInitialAmount = Number(cashLedger.initial) || 0;
  const cashAdditionalAmount = Number(cashLedger.additional) || 0;
  const cashUsedAmount = cashSpentByCurrency[cashLedgerCurrency] || 0;
  const expectedCashBalance = cashInitialAmount + cashAdditionalAmount - cashUsedAmount;
  const actualCashBalance = cashLedger.actualRemaining === '' || cashLedger.actualRemaining === null || cashLedger.actualRemaining === undefined
    ? null
    : Number(cashLedger.actualRemaining);
  const cashDifference = actualCashBalance === null || !Number.isFinite(actualCashBalance)
    ? null
    : actualCashBalance - expectedCashBalance;
  const unassignedPaymentCount = (expenses || []).filter(expense => !expense.paymentMethod).length;
  const updateCashLedger = (updates) => {
    if (activeCashWalletId) {
      const nextWallets = allCashWallets.map(wallet => wallet.id === activeCashWalletId
        ? { ...wallet, ...updates }
        : wallet);
      saveBudgetSettings({ ...budgetSettings, cashWallets: nextWallets, cashLedgerCurrency: cashLedger.currency });
      return;
    }
    const currentLedger = cashLedgers[cashLedgerCurrency] || {};
    saveBudgetSettings({
      ...budgetSettings,
      cashLedgerCurrency,
      cashLedgers: {
        ...cashLedgers,
        [cashLedgerCurrency]: { ...currentLedger, ...updates }
      }
    });
  };
  const addCashWallet = () => {
    const currency = getCashWalletCreationCurrency({
      selectedCurrency: cashLedgerCurrency,
      currencyChoices: cashCurrencyChoices,
      fallbackCurrency: defaultCashCurrency
    });
    const newWallet = createCashWallet({ id: makeEntityId(), currency });
    saveBudgetSettings({
      ...budgetSettings,
      cashWallets: [...allCashWallets, newWallet],
      cashLedgerCurrency: currency
    });
    setCashWalletId(newWallet.id);
  };
  const removeCashWallet = (walletId) => {
    if (isReadOnlyTrip) return;
    const wallet = allCashWallets.find(candidate => candidate.id === walletId);
    if (!wallet) return;
    const confirmed = window.confirm(`"${wallet.name}"을 삭제할까요?\n환전·인출·잔액 기록도 함께 삭제됩니다.`);
    if (!confirmed) return;

    const nextState = removeCashWalletState({
      wallets: allCashWallets,
      walletId,
      activeWalletId: activeCashWalletId,
      selectedCurrency: cashLedgerCurrency,
      fallbackCurrency: defaultCashCurrency
    });
    const nextCashLedgers = { ...cashLedgers };
    if (!Array.isArray(budgetSettings.cashWallets) && wallet.id === wallet.currency) {
      delete nextCashLedgers[wallet.currency];
    }
    saveBudgetSettings({
      ...budgetSettings,
      cashWallets: nextState.wallets,
      cashLedgers: nextCashLedgers,
      cashLedgerCurrency: nextState.cashLedgerCurrency
    });
    setCashWalletId(nextState.activeWalletId);
  };
  const editingExpense = expenses.find(expense => expense.id === editingExpenseId);
  const actionExpense = expenses.find(expense => expense.id === expenseAction);
  const expenseGroups = Array.from(expenses.reduce((groups, expense) => {
    const day = getExpenseDay(expense);
    if (!groups.has(day)) groups.set(day, []);
    groups.get(day).push(expense);
    return groups;
  }, new Map()), ([day, rows]) => ({ day, rows })).sort((first, second) => first.day - second.day);
  const actionDayExpenses = actionExpense ? expenseGroups.find(group => group.day === getExpenseDay(actionExpense)).rows : [];
  const actionExpensePosition = actionDayExpenses.indexOf(actionExpense);
  const closeExpenseActions = () => { setExpenseAction(null); setConfirmExpenseRemoval(false); };
  const runExpenseAction = action => { closeExpenseActions(); action(); };
  const budgetLimitKRW = getBudgetLimit(budgetSettings);
  const fixedBudgetRates = budgetSettings.budgetExchangeRates;
  const budgetSpentKRW = fixedBudgetRates
    ? expenses.reduce((sum, expense) => sum + (getExpenseKRW(expense, exchangeRates, budgetSettings, { useBudgetRate: true }) ?? 0), 0)
    : totalSpentKRW;
  const budgetBalanceKRW = budgetLimitKRW - budgetSpentKRW;
  const budgetProgress = budgetLimitKRW > 0 ? (budgetSpentKRW / budgetLimitKRW) * 100 : 0;
  const budgetBalanceLabel = budgetLimitKRW > 0
    ? `${budgetBalanceKRW >= 0 ? '남은 예산' : '예산 초과'} ${formatExpenseKRW(Math.abs(budgetBalanceKRW))}`
    : '예산 한도 없음';
  const budgetCurrency = budgetSettings.travelCurrency || 'KRW';
  const liveBudgetCurrencyRate = getEffectiveExchangeRate(budgetCurrency, exchangeRates, budgetSettings);
  const budgetCurrencyRate = fixedBudgetRates ? getBudgetExpenseRate(budgetCurrency, budgetSettings) : liveBudgetCurrencyRate;
  const lockableBudgetRates = budgetPanel === 'category'
    ? createBudgetRateSnapshot([budgetCurrency, ...expenses.map(expense => expense.currency), ...Object.keys(exchangeRates),
      ...Object.keys(budgetSettings.exchangeRates || {}), ...Object.keys(budgetSettings.manualRates || {})].filter(Boolean),
    exchangeRates, budgetSettings, formatLocalDate(new Date()))
    : null;
  const hasLockableBudgetRate = Object.keys(lockableBudgetRates?.rates || {}).some(code => code !== 'KRW');
  const localBudgetBalance = budgetLimitKRW > 0 && budgetCurrency !== 'KRW' && budgetCurrencyRate > 0
    ? `약 ${getCurrencySymbol(budgetCurrency)}${Math.round(Math.abs(budgetBalanceKRW) / budgetCurrencyRate).toLocaleString('ko-KR')} ${budgetCurrency}`
    : '';
  const categoryTotalsKRW = useMemo(() => (expenses || []).reduce((totals, expense) => {
    const category = expenseCategory(expense.category).value;
    const budgetAmount = getExpenseKRW(expense, exchangeRates, budgetSettings, { useBudgetRate: true });
    totals[category] = (totals[category] || 0) + (budgetAmount ?? 0);
    return totals;
  }, {}), [expenses, exchangeRates, budgetSettings]);
  const categoryBudgetEntries = EXPENSE_CATEGORIES.map(category => ({
    ...category,
    spent: categoryTotalsKRW[category.value] || 0,
    budget: Number(budgetSettings.categoryBudgets?.[category.value] ?? (category.value === 'lodging' ? budgetSettings.categoryBudgets?.stay : undefined)) || 0
  }));
  const statistics = useMemo(() => summarizeTripExpenses(activeTrip), [activeTrip]);
  const statisticsNotice = statistics.excludedCount ? `환율 미확인 ${statistics.excludedCount}건은 통계에서 제외했어요.` : '';
  const statisticMoney = value => value == null ? '—' : formatExpenseKRW(value);
  const statisticsTotal = statistics.recordedCount || !statistics.excludedCount ? statistics.totalKRW : null;
  const budgetPanelItems = [
    { key: 'exchange', label: '통화 설정', activeColor: '#1d4ed8', activeBackground: '#dbeafe' },
    { key: 'category', label: '예산 설정', activeColor: '#92400e', activeBackground: '#fef3c7' },
    { key: 'cash', label: '현금 정산', activeColor: '#92400e', activeBackground: '#fef3c7' },
    { key: 'settlement', label: '함께 정산', activeColor: '#0f766e', activeBackground: '#ccfbf1' },
    { key: 'stats', label: '통계', activeColor: '#7c3aed', activeBackground: '#ede9fe' }
  ];
  const todayItinerarySummary = useMemo(() => {
    if (!activeTrip || !activeTrip.startDate) return null;
    const start = new Date(`${activeTrip.startDate}T00:00:00`);
    if (Number.isNaN(start.getTime())) return null;
    const now = new Date();
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const tripDay = Math.round((today - start) / 86400000) + 1;
    const dayPlan = itinerary.find(day => parseDay(day.day) === tripDay);
    if (!dayPlan) return { status: tripDay < 1 ? 'upcoming' : 'past', day: tripDay };
    const nowMinutes = now.getHours() * 60 + now.getMinutes();
    const items = [...(dayPlan.items || [])].sort((a, b) => (a.time || '23:59').localeCompare(b.time || '23:59'));
    const nextItem = items.find(item => {
      const [hour, minute] = String(item.time || '23:59').split(':').map(Number);
      return hour * 60 + minute >= nowMinutes;
    });
    const currentItem = [...items].reverse().find(item => {
      const [hour, minute] = String(item.time || '00:00').split(':').map(Number);
      return hour * 60 + minute <= nowMinutes;
    });
    return { status: 'ongoing', day: tripDay, dayPlan, nextItem, currentItem };
  }, [activeTrip, itinerary]);
  const getDayConflictWarnings = (dayPlan) => {
    const items = [...(dayPlan?.items || [])].filter(item => item.time);
    const warnings = [];
    for (let index = 1; index < items.length; index += 1) {
      const previous = items[index - 1];
      const current = items[index];
      const [prevHour, prevMinute] = previous.time.split(':').map(Number);
      const [currentHour, currentMinute] = current.time.split(':').map(Number);
      const gap = (currentHour * 60 + currentMinute) - (prevHour * 60 + prevMinute);
      if (gap < 0) {
        warnings.push(`${previous.displayName || previous.name} 이후 시간이 거꾸로 설정되어 있어요.`);
      }
    }
    return warnings;
  };
  const expenseCurrencyCode = expenseInput.currency || budgetSettings.travelCurrency || 'KRW';
  const expenseCurrencyChoices = Array.from(new Set([
    budgetSettings.travelCurrency, ...(favoriteCurrencies || []), ...expenses.map(expense => expense.currency),
    expenseInput.currency, 'USD', 'KRW'
  ].filter(Boolean)));
  const expenseDayChoices = [
    { value: 0, label: '여행 전 준비' },
    ...itinerary.map(dayPlan => {
      const dayNumber = parseInt(dayPlan.day, 10);
      const actualDate = activeTrip?.startDate ? getActualDateForDay(activeTrip.startDate, dayNumber) : '';
      return { value: dayNumber, label: `${dayNumber}일차${actualDate ? ` · ${actualDate}` : ''}` };
    })
  ];
  const expenseQuickCurrencyCodes = Array.from(new Set([
    budgetSettings.travelCurrency, 'KRW', ...(favoriteCurrencies || []).slice(0, 3)
  ].filter(Boolean)));
  const expenseCurrencyQuickOptions = expenseQuickCurrencyCodes.map(code => ({
    value: code, label: `${getCurrencySymbol(code)} ${code}`, title: `${getCurrencyNameKO(code)} (${code})`
  }));
  const preparationLabels = Array.from(new Set([
    '항공비', '숙박비',
    ...(Array.isArray(budgetSettings.preTripExpenseLabels) ? budgetSettings.preTripExpenseLabels : []),
    ...expenses.filter(expense => getExpenseDay(expense) === 0).map(expense => expense.preTripExpenseLabel)
  ].map(getPreparationLabel).filter(Boolean)));
  const useFloatingPlacePanel = true;
  const canAddSelectedPlaceToItinerary = Boolean(activeTripId && !isReadOnlyTrip);

  const renderCashWalletControls = () => (
    <div className="cash-wallet-controls">
      <span className="cash-wallet-controls-label">통화별 현금 지갑</span>
      {cashWallets.map(wallet => (
        <div className="cash-wallet-chip" key={`cash-wallet-${wallet.id}`}>
          <button
            type="button"
            className={`cash-wallet-select${activeCashWalletId === wallet.id ? ' is-active' : ''}`}
            onClick={() => { setCashWalletId(wallet.id); saveBudgetSettings({ ...budgetSettings, cashLedgerCurrency: wallet.currency }); }}
            aria-pressed={activeCashWalletId === wallet.id}
          >
            {wallet.name} · {wallet.currency}
          </button>
          {!isReadOnlyTrip && (
            <button
              type="button"
              className="cash-wallet-delete"
              onClick={(event) => { event.stopPropagation(); removeCashWallet(wallet.id); }}
              aria-label={`${wallet.name} 삭제`}
              title="지갑 삭제"
            >
              <Trash2 size={12} aria-hidden="true" />
            </button>
          )}
        </div>
      ))}
      {!isReadOnlyTrip && <button type="button" className="cash-wallet-add" onClick={addCashWallet}>+ 지갑 추가</button>}
    </div>
  );

  const renderCashReconciliationPanel = () => (
    <div className="cash-reconciliation-card" style={{ padding: '16px', backgroundColor: '#fffaf0', border: '1px solid #fde68a', borderRadius: '16px', marginBottom: '18px' }}>
      <div className="cash-reconciliation-panel-heading">
        <span><strong className="cash-reconciliation-toggle-title">현금 정산</strong><span className="cash-reconciliation-toggle-description">환전·인출한 금액과 현금 지출을 비교해 잔액을 확인하세요.</span></span>
        <span className={`cash-reconciliation-status-chip${cashDifference === null ? ' is-pending' : cashDifference === 0 ? ' is-matched' : ' is-mismatch'}`}>{cashDifference === null ? '입력 필요' : cashDifference === 0 ? '정산 일치' : '확인 필요'}</span>
      </div>
      <div className="cash-reconciliation-panel">
        <div className="cash-reconciliation-panel-heading">
        <span style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}><strong>정산 통화</strong><small style={{ color: '#a16207', fontSize: '9px', fontWeight: '700' }}>기본 여행 통화와 즐겨찾기 통화만 표시</small></span>
          <select value={cashLedgerCurrency} onChange={(e) => { const wallet = cashWallets.find(candidate => candidate.currency === e.target.value); setCashWalletId(wallet?.id || null); saveBudgetSettings({ ...budgetSettings, cashLedgerCurrency: e.target.value }); }} aria-label="현금 정산 통화">
            {cashCurrencyChoices.map(code => <option key={`cash-ledger-currency-${code}`} value={code}>{getCurrencySymbol(code)} {getCurrencyNameKO(code)} ({code})</option>)}
          </select>
        </div>
        {renderCashWalletControls()}
        {activeCashWalletId && <label style={{ display: 'block', marginBottom: '12px', color: '#92400e', fontSize: '10px', fontWeight: '900' }}>지갑 이름<input type="text" value={cashLedger.name || ''} onChange={(event) => updateCashLedger({ name: event.target.value })} placeholder="예: 지갑 1" style={{ width: '100%', boxSizing: 'border-box', marginTop: '6px', padding: '9px 10px', border: '1px solid #fde68a', borderRadius: '9px', background: 'white' }} /></label>}
        <div className="cash-reconciliation-fields">
          <div className="expense-form-field"><label className="expense-form-label" htmlFor="cash-initial-input">여행 전 환전·인출</label><div className="expense-form-amount-control cash-reconciliation-input"><span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span><input id="cash-initial-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.initial ?? ''} onChange={(e) => updateCashLedger({ initial: e.target.value })} placeholder="0" aria-label={`여행 전 환전·인출 금액(${cashLedgerCurrency})`} /></div></div>
          <div className="expense-form-field"><label className="expense-form-label" htmlFor="cash-additional-input">추가 환전·인출</label><div className="expense-form-amount-control cash-reconciliation-input"><span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span><input id="cash-additional-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.additional ?? ''} onChange={(e) => updateCashLedger({ additional: e.target.value })} placeholder="0" aria-label={`추가 환전·인출 금액(${cashLedgerCurrency})`} /></div></div>
          <div className="expense-form-field"><label className="expense-form-label" htmlFor="cash-actual-input">실제 남은 현금</label><div className="expense-form-amount-control cash-reconciliation-input"><span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span><input id="cash-actual-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.actualRemaining ?? ''} onChange={(e) => updateCashLedger({ actualRemaining: e.target.value })} placeholder="확인 후 입력" aria-label={`실제 남은 현금(${cashLedgerCurrency})`} /></div></div>
        </div>
        <div className="cash-reconciliation-summary"><div><span>현금 사용</span><strong>{getCurrencySymbol(cashLedgerCurrency)}{cashUsedAmount.toLocaleString()}</strong></div><div><span>예상 잔액</span><strong>{getCurrencySymbol(cashLedgerCurrency)}{expectedCashBalance.toLocaleString()}</strong></div><div className={cashDifference === null ? '' : cashDifference === 0 ? 'is-matched' : 'is-mismatch'}><span>차이</span><strong>{cashDifference === null ? '실제 잔액 입력 필요' : `${cashDifference >= 0 ? '+' : ''}${getCurrencySymbol(cashLedgerCurrency)}${cashDifference.toLocaleString()}`}</strong></div></div>
        <p className={`cash-reconciliation-status${cashDifference === 0 ? ' is-matched' : cashDifference !== null ? ' is-mismatch' : ''}`} role="status" aria-live="polite">{cashDifference === null ? '실제 남은 현금을 입력하면 예상 잔액과 비교할 수 있어요.' : cashDifference === 0 ? '정산 일치 · 입력한 현금과 예상 잔액이 같습니다.' : `확인 필요 · 실제 잔액이 예상보다 ${getCurrencySymbol(cashLedgerCurrency)}${Math.abs(cashDifference).toLocaleString()} ${cashDifference > 0 ? '많습니다.' : '적습니다.'}`}</p>
        {unassignedPaymentCount > 0 && <p className="cash-reconciliation-note">결제 수단이 지정된 현금 지출만 현금 사용액에 반영됩니다. 아직 결제 수단이 없는 지출 {unassignedPaymentCount}건이 있습니다.</p>}
      </div>
    </div>
  );

  const renderCurrencyManagerPanel = () => (
    <div className="currency-manager-card" style={{ padding: '14px 16px', backgroundColor: '#f8fafc', border: '1px solid #e2e8f0', borderRadius: '16px', marginBottom: '18px' }}>
      <div className="currency-manager-panel-heading"><span><strong className="currency-manager-toggle-title">즐겨찾기 통화</strong><span className="currency-manager-toggle-description">지출 입력에서 빠르게 선택할 통화를 관리하세요.</span></span><span className="currency-manager-count">{(favoriteCurrencies || []).length}개</span></div>
      <div className="currency-manager-panel">
        <select value="" onChange={(e) => addFavoriteCurrency(e.target.value)} aria-label="즐겨찾기 통화 추가"><option value="">＋ 통화 추가</option>{SUPPORTED_CURRENCY_CODES.filter(code => !(favoriteCurrencies || []).includes(code)).map(code => <option key={`favorite-currency-option-${code}`} value={code}>{getCurrencySymbol(code)} {getCurrencyNameKO(code)} ({code})</option>)}</select>
        <div className="currency-manager-chips">{(favoriteCurrencies || []).length === 0 ? <span>즐겨찾기 통화가 없습니다.</span> : (favoriteCurrencies || []).map(code => <div key={`favorite-currency-${code}`} className={`currency-manager-chip${expenseCurrencyCode === code ? ' is-selected' : ''}`}><button type="button" onClick={() => setExpenseInput(current => ({ ...current, currency: code, conversionMode: 'auto', manualAmountKRW: '', manualExchangeRate: '' }))} title={`${getCurrencyNameKO(code)}를 지출 입력 통화로 선택`}>{getCurrencySymbol(code)} {code}</button><button type="button" onClick={() => removeFavoriteCurrency(code)} aria-label={`${getCurrencyNameKO(code)} 즐겨찾기에서 제거`} title="즐겨찾기에서 제거">×</button></div>)}</div>
      </div>
    </div>
  );

  const renderSettlementPanel = () => {
    const participantNames = Object.fromEntries(settlementParticipants.map(person => [person.id, person.name]));
    const formatSettlementAmount = (amount) => `₩${Math.round(Number(amount) || 0).toLocaleString()}`;

    return (
      <div className="settlement-panel" aria-label="여행 경비 정산">
        <div className="settlement-panel-heading">
          <div>
            <strong>함께 정산</strong>
            <span>지출자와 함께 사용한 사람을 기준으로 자동 계산합니다.</span>
          </div>
          <span className="settlement-panel-total">총 {formatSettlementAmount(settlementResult.totalKRW)}</span>
        </div>
        {expenseConversionNotice && <p className="expense-conversion-notice">{expenseConversionNotice}</p>}

        <div className="settlement-summary-grid">
          <div><span>정산 지출</span><strong>{settlementResult.expenseCount}건</strong></div>
          <div><span>참여자</span><strong>{settlementParticipants.length}명</strong></div>
          <div><span>총 부담액</span><strong>{formatSettlementAmount(settlementResult.totalKRW)}</strong></div>
        </div>

        {expenses.length === 0 ? (
          <p className="settlement-empty">지출을 추가하면 사람별 정산 금액이 표시됩니다.</p>
        ) : (
          <>
            <div className="settlement-transfer-list">
              <div className="settlement-section-heading"><strong>정산 방법</strong><span>누구에게 얼마를 보내면 되는지 안내합니다.</span></div>
              {settlementResult.transfers.length === 0 ? (
                <p className="settlement-empty">현재 정산할 금액이 없습니다.</p>
              ) : settlementResult.transfers.map(transfer => (
                <div className="settlement-transfer-row" key={`settlement-transfer-${transfer.fromId}-${transfer.toId}`}>
                  <span>{participantNames[transfer.fromId] || '참여자'} → {participantNames[transfer.toId] || '참여자'}</span>
                  <strong>{formatSettlementAmount(transfer.amountKRW)}</strong>
                </div>
              ))}
            </div>
            <div className="settlement-people-list" aria-label="사람별 정산 결과">
              <div className="settlement-section-heading"><strong>사람별 정산</strong><span>결제한 금액과 실제 부담액의 차이입니다.</span></div>
              {settlementResult.people.map(person => {
                const balanceLabel = person.balanceKRW > 0
                  ? `받을 금액 +${formatSettlementAmount(person.balanceKRW)}`
                  : person.balanceKRW < 0
                    ? `낼 금액 ${formatSettlementAmount(Math.abs(person.balanceKRW))}`
                    : '정산 완료';
                return (
                  <div className="settlement-person-row" key={`settlement-result-${person.id}`}>
                    <div>
                      <strong>{person.name}</strong>
                      <span>결제 {formatSettlementAmount(person.paidKRW)} · 부담 {formatSettlementAmount(person.shareKRW)}</span>
                    </div>
                    <b className={person.balanceKRW > 0 ? 'is-credit' : person.balanceKRW < 0 ? 'is-debit' : 'is-even'}>{balanceLabel}</b>
                  </div>
                );
              })}
            </div>


          </>
        )}
        <div className="settlement-participant-manager">
          <div className="settlement-section-heading">
            <strong>정산 참여자</strong>
            <span>여행에 함께한 사람을 추가하세요.</span>
          </div>
          {!isReadOnlyTrip && (
            <form className="settlement-participant-add" onSubmit={(event) => { event.preventDefault(); addSettlementParticipant(); }}>
              <input
                type="text"
                value={settlementParticipantName}
                onChange={event => setSettlementParticipantName(event.target.value)}
                placeholder="예: 지수"
                aria-label="정산 참여자 이름"
                maxLength={30}
              />
              <button type="submit" disabled={!settlementParticipantName.trim()}>추가</button>
            </form>
          )}
          <div className="settlement-participant-chips">
            {settlementParticipants.map(person => (
              <span className="settlement-participant-chip" key={`settlement-person-${person.id}`}>
                {person.name}
                {person.id !== 'self' && !isReadOnlyTrip && (
                  <button type="button" onClick={() => removeSettlementParticipant(person.id)} aria-label={`${person.name} 정산 참여자에서 제거`}>×</button>
                )}
              </span>
            ))}
          </div>
        </div>

        <p className="settlement-panel-note">공동 지출은 선택한 사람 수로 1/n 계산하며, 기존 지출은 ‘나’의 개인 지출로 처리합니다.</p>
      </div>
    );
  };

  const renderExpenseFields = (input, setInput, { id = 'expense', original } = {}) => {
    const update = fields => setInput(current => ({ ...current, ...fields }));
    const currency = input.currency || budgetSettings.travelCurrency || 'KRW';
    const currencySymbol = getCurrencySymbol(currency);
    const amount = Number(input.amount);
    const originalAmount = original && Number(original.amount) === amount && (original.currency || 'KRW') === currency;
    const conversionMode = input.conversionMode === 'recorded' || !input.conversionMode
      ? (originalAmount ? 'recorded' : 'auto')
      : input.conversionMode;
    const previousConversion = conversionMode === 'recorded';
    const conversion = resolveExpenseConversion(input, original, exchangeRates, budgetSettings);
    const amountKRW = conversion ? getExpenseAmountKRW({ amount, currency, ...conversion }) : null;
    const quote = conversion?.exchangeRate ?? (conversionMode === 'auto' ? getEffectiveExchangeRate(currency, exchangeRates, budgetSettings) : null);
    const changeCurrency = code => {
      if (code !== currency) update({ currency: code, conversionMode: 'auto', manualAmountKRW: '', manualExchangeRate: '' });
    };
    const changeConversionMode = mode => update({
      conversionMode: mode,
      ...(mode === 'manual-krw' && !input.manualAmountKRW && { manualAmountKRW: String(amountKRW ?? '') }),
      ...(mode === 'manual-rate' && !input.manualExchangeRate && { manualExchangeRate: String(quote ?? '') })
    });
    const extraCurrencies = Array.from(new Set([currency, ...expenseCurrencyChoices, ...SUPPORTED_CURRENCY_CODES]))
      .filter(code => !expenseQuickCurrencyCodes.includes(code));
    const categoryChoices = input.category && !EXPENSE_CATEGORIES.some(option => option.value === input.category)
      ? [...EXPENSE_CATEGORIES, { value: input.category, label: '기존 분류' }]
      : EXPENSE_CATEGORIES;
    const paymentChoices = original && !PAYMENT_METHODS.some(method => method.value === original.paymentMethod)
      ? [{ value: original.paymentMethod || '', label: getPaymentMethodLabel(original.paymentMethod) }, ...PAYMENT_METHODS]
      : PAYMENT_METHODS;
    const dayChoices = expenseDayChoices.some(option => option.value === input.day)
      ? expenseDayChoices
      : [...expenseDayChoices, { value: input.day, label: `${input.day}일차` }];
    return (
      <div className="expense-editor-fields">
        <section className="expense-editor-section">
          <label className="expense-form-label" htmlFor={`${id}-description-input`}>지출 내용</label>
          <input id={`${id}-description-input`} className="expense-form-control" placeholder="예: 저녁 식사, 택시비"
            value={input.desc} onChange={event => update({ desc: event.target.value })} maxLength={120} required />
          <div className="expense-form-row expense-editor-date-time">
            <div className="expense-form-field">
              <label className="expense-form-label" htmlFor={`${id}-day-select`}>지출 날짜</label>
              <select id={`${id}-day-select`} className="expense-form-control" value={input.day}
                onChange={event => update({ day: Number(event.target.value) })}>
                {dayChoices.map(day => <option key={day.value} value={day.value}>{day.label}</option>)}
              </select>
            </div>
            <div className="expense-form-field">
              <ScrollTimeInput value={input.time} onChange={time => update({ time })} label="소비 시간" variant="expense" compact />
            </div>
          </div>
          {getExpenseDay(input) === 0 && <div>
            <label className="expense-form-label" htmlFor={`${id}-preparation`}>여행 전 준비 항목 (선택)</label>
            <input id={`${id}-preparation`} className="expense-form-control" list={`${id}-preparations`}
              maxLength={32} value={input.preparationLabel || ''} placeholder="예: 항공비, 숙박비"
              onChange={event => update({ preparationLabel: event.target.value })} />
            <datalist id={`${id}-preparations`}>{preparationLabels.map(label => <option key={label} value={label} />)}</datalist>
          </div>}
        </section>
        <section className="expense-editor-section">
          <label className="expense-form-label" htmlFor={`${id}-amount-input`}>금액 · {currencySymbol} {currency}</label>
          <div className="expense-form-amount-control">
            <span aria-hidden="true">{currencySymbol}</span>
            <input id={`${id}-amount-input`} type="number" min="0" step="any" inputMode="decimal" placeholder="0" required
              aria-label={`지출 금액(${currency})`} value={input.amount} onChange={event => update({ amount: event.target.value })} />
          </div>
          <div className="expense-editor-options">
            <div className="expense-form-label">사용 통화</div>
            <div className="expense-currency-choice-row has-additional">
              <ExpenseChoiceGroup options={expenseCurrencyQuickOptions} value={currency} onChange={changeCurrency}
                ariaLabel="빠른 지출 입력 통화" className="expense-currency-choice-group" />
              <select className="expense-form-control expense-editor-currency-select" aria-label="전체 통화 선택"
                value={extraCurrencies.includes(currency) ? currency : ''}
                onChange={event => { if (event.target.value) changeCurrency(event.target.value); }}>
                <option value="" disabled>통화 추가</option>
                {extraCurrencies.map(code => <option key={code} value={code}>{code} · {getCurrencyNameKO(code)}</option>)}
              </select>
            </div>
          </div>
          <div>
            <div className="expense-form-label">결제 수단</div>
            <ExpenseChoiceGroup options={paymentChoices} value={input.paymentMethod}
              onChange={paymentMethod => update({ paymentMethod })} ariaLabel="지출 결제 수단" className="expense-payment-choice-group" />
          </div>
          {currency !== 'KRW' && <div className="expense-editor-conversion" aria-live="polite">
            <div><span>원화 환산</span><strong>{amount > 0 ? formatExpenseKRW(amountKRW) : '—'}</strong></div>
            <small>{previousConversion && amountKRW !== null
              ? '저장된 원화 금액'
              : conversionMode === 'manual-krw' ? '직접 입력한 원화 금액'
              : quote ? `1 ${currency} = ₩${quote.toLocaleString('ko-KR', { maximumFractionDigits: 6 })}`
              : conversionMode === 'manual-rate' ? '적용할 환율을 입력해주세요.'
              : '현재 환율을 확인할 수 없어요. 원래 통화로 저장할 수 있어요.'}</small>
          </div>}
          {currency !== 'KRW' && <details className="expense-manual-conversion">
            <summary>직접 환산 (선택)</summary>
            <label className="expense-form-field">
              <span className="expense-form-label">환산 방식</span>
              <select className="expense-form-control" value={conversionMode} onChange={event => changeConversionMode(event.target.value)}>
                {originalAmount && <option value="recorded">저장된 환산 유지</option>}
                <option value="auto">자동 환산</option>
                <option value="manual-krw">원화 금액 직접 입력</option>
                <option value="manual-rate">환율 직접 입력</option>
              </select>
            </label>
            {conversionMode === 'manual-krw' && <label className="expense-form-field">
              <span className="expense-form-label">원화 환산 금액 (원)</span>
              <input className="expense-form-control" type="number" min="0" step="1" inputMode="numeric"
                value={input.manualAmountKRW ?? ''} onChange={event => update({ manualAmountKRW: event.target.value })} />
            </label>}
            {conversionMode === 'manual-rate' && <label className="expense-form-field">
              <span className="expense-form-label">환율 (1 {currency}당 원화)</span>
              <input className="expense-form-control" type="number" min="0" step="any" inputMode="decimal"
                value={input.manualExchangeRate ?? ''} onChange={event => update({ manualExchangeRate: event.target.value })} />
            </label>}
          </details>}
        </section>
        <section className="expense-editor-section">
          <div className="expense-form-label">카테고리</div>
          <ExpenseChoiceGroup options={categoryChoices} value={input.category} onChange={category => update({ category })}
            ariaLabel="지출 카테고리" className="expense-category-choice-group" />
          <label className="expense-form-label" htmlFor={`${id}-memo`}>메모 (선택)</label>
          <textarea id={`${id}-memo`} className="expense-form-control" rows={2} maxLength={500}
            value={input.memo} onChange={event => update({ memo: event.target.value })} />
        </section>
        <details className="expense-editor-section">
          <summary>함께 정산 · {input.participantIds.length}명</summary>
          <ExpenseSplitFields participants={settlementParticipants} payerId={input.payerId} participantIds={input.participantIds}
            participantIdsExplicit={input.participantIdsExplicit} onChange={update} compact={id !== 'expense'} />
        </details>
      </div>
    );
  };

  const renderExpenseEditor = (editing) => {
    const input = editing ? expenseEditInput : expenseInput;
    const original = editing ? editingExpense : undefined;
    const onClose = editing ? cancelEditingExpense : () => setAddingExpense(false);
    const submit = editing ? saveExpenseEdit : addExpense;
    return (
      <ExpenseDialog title={editing ? '지출 수정' : '지출 추가'} onClose={onClose}
        footer={<><button type="button" className="expense-secondary-button" onClick={onClose}>취소</button>
          <button type="submit" className="expense-primary-button" form="expense-dialog-form"
            disabled={!isValidExpense(input, original)}>{editing ? '변경사항 저장' : '지출 저장'}</button></>}>
        <form id="expense-dialog-form" onSubmit={event => { event.preventDefault(); submit(); }}>
          {renderExpenseFields(input, editing ? setExpenseEditInput : setExpenseInput, { id: 'expense-dialog', original })}
        </form>
      </ExpenseDialog>
    );
  };

  const exportBudgetStatisticsAsImage = () => {
    if (!activeTrip) return;
    const paymentLabels = EXPENSE_PAYMENT_LABELS;
    const paymentColors = { cash: '#10b981', card: '#2563eb', transfer: '#8b5cf6', unassigned: '#f59e0b' };
    const categoryColors = ['#8b5cf6', '#2563eb', '#10b981', '#f59e0b', '#ef4444', '#ec4899', '#06b6d4', '#64748b'];
    const categoryStats = EXPENSE_CATEGORIES.map(category => ({ ...category, spent: statistics.byCategory[category.value] ?? 0 })).filter(category => category.spent > 0);
    const categoryTotalKRW = categoryStats.reduce((sum, category) => sum + category.spent, 0);
    const paymentStats = Object.entries(paymentLabels).map(([key, label]) => ({ key, label, amount: statistics.byPayment[key] || 0 }));
    const dailyStats = Object.entries(statistics.byDay).filter(([, amount]) => amount !== null).sort(([first], [second]) => Number(first) - Number(second));
    const exportTextScale = 1.28;
    const categoryRowHeight = 44;
    const analysisPanelHeight = Math.max(500, 150 + Math.max(categoryStats.length, 1) * categoryRowHeight);
    const dailyRowHeight = 46;
    const dailyPanelY = 520 + analysisPanelHeight + 30;
    const dailyPanelHeight = Math.max(210, 105 + Math.max(dailyStats.length, 1) * dailyRowHeight);
    const footerY = dailyPanelY + dailyPanelHeight + 45;
    const canvas = document.createElement('canvas');
    canvas.width = 1200;
    canvas.height = footerY + 40;
    const context = canvas.getContext('2d');
    if (!context) return;
    const ctx = context;
    const roundedRect = (x, y, width, height, radius) => {
      ctx.beginPath();
      ctx.moveTo(x + radius, y);
      ctx.arcTo(x + width, y, x + width, y + height, radius);
      ctx.arcTo(x + width, y + height, x, y + height, radius);
      ctx.arcTo(x, y + height, x, y, radius);
      ctx.arcTo(x, y, x + width, y, radius);
      ctx.closePath();
    };
    const drawText = (value, x, y, size, color, weight = 600, align = 'left') => {
      ctx.font = `${weight} ${Math.round(size * exportTextScale)}px Arial, "Apple SD Gothic Neo", sans-serif`;
      ctx.fillStyle = color;
      ctx.textAlign = align;
      ctx.textBaseline = 'alphabetic';
      ctx.fillText(String(value), x, y);
    };
    const formatKRW = (value) => `₩${Math.round(Number(value) || 0).toLocaleString('ko-KR')}`;
    const truncate = (value, maxLength = 24) => {
      const text = String(value || '');
      return text.length > maxLength ? `${text.slice(0, maxLength - 1)}…` : text;
    };
    const drawCard = (x, y, width, height, fill = '#ffffff', stroke = '#e2e8f0') => {
      roundedRect(x, y, width, height, 22);
      ctx.fillStyle = fill;
      ctx.fill();
      ctx.strokeStyle = stroke;
      ctx.lineWidth = 2;
      ctx.stroke();
    };

    ctx.fillStyle = '#f8fafc';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    drawCard(40, 36, 1120, 105, '#ffffff', '#e9d5ff');
    drawText(BRAND_NAME_EN.toUpperCase(), 72, 78, 17, '#7c3aed', 900);
    drawText(truncate(activeTrip.name || '여행 지출 통계', 34), 72, 116, 28, '#0f172a', 900);
    drawText(`${expenses.length}건 · ${itinerary.length}일`, 1128, 91, 13, '#64748b', 800, 'right');
    drawText('지출 통계 리포트', 1128, 116, 12, '#8b5cf6', 800, 'right');

    const heroGradient = ctx.createLinearGradient(40, 170, 1160, 390);
    heroGradient.addColorStop(0, '#6d28d9');
    heroGradient.addColorStop(1, '#4f46e5');
    roundedRect(40, 170, 1120, 220, 24);
    ctx.fillStyle = heroGradient;
    ctx.fill();
    drawText('총 지출 · 한화 환산', 74, 215, 14, '#ddd6fe', 800);
    drawText(statisticMoney(statisticsTotal), 74, 270, 42, '#ffffff', 900);
    drawText(`여행 중 일평균 ${statisticMoney(statistics.averageDailyKRW)} · 1인당 ${statisticMoney(statistics.perPersonKRW)} · 하루 1인당 ${statisticMoney(statistics.dailyPerPersonKRW)}`, 76, 310, 14, '#ede9fe', 800);
    drawText('예산 사용률', 1124, 215, 13, '#ddd6fe', 800, 'right');
    drawText(budgetLimitKRW > 0 ? `${budgetProgress.toFixed(1)}%` : '미설정', 1124, 264, 30, '#ffffff', 900, 'right');
    drawText(`예산 한도 ${formatKRW(budgetLimitKRW)}`, 1124, 300, 13, '#ede9fe', 700, 'right');
    roundedRect(74, 344, 1052, 10, 5);
    ctx.fillStyle = 'rgba(255,255,255,0.25)';
    ctx.fill();
    if (budgetProgress > 0) {
      roundedRect(74, 344, Math.max(10, 1052 * Math.min(budgetProgress, 100) / 100), 10, 5);
      ctx.fillStyle = '#fef08a';
      ctx.fill();
    }
    drawText(budgetBalanceLabel, 1124, 378, 12, '#fef9c3', 800, 'right');

    const kpiItems = [
      ['기록된 지출', `${expenses.length}건`],
      ['평균 지출', formatKRW(statistics.recordedCount ? statistics.totalKRW / statistics.recordedCount : 0)],
      ['가장 큰 카테고리', categoryStats.length ? `${categoryStats.slice().sort((a, b) => b.spent - a.spent)[0].emoji} ${truncate(categoryStats.slice().sort((a, b) => b.spent - a.spent)[0].label, 13)}` : '기록 없음']
    ];
    kpiItems.forEach(([label, value], index) => {
      const x = 40 + index * 373;
      drawCard(x, 410, 354, 82, '#ffffff', '#e9d5ff');
      drawText(label, x + 18, 441, 11, '#8b7bb5', 800);
      drawText(value, x + 18, 472, 19, '#4c1d95', 900);
    });

    drawCard(40, 520, 680, analysisPanelHeight, '#ffffff', '#e9d5ff');
    drawText('카테고리별 지출 비중', 68, 562, 16, '#5b21b6', 900);
    drawText('원화 환산 기준', 692, 562, 11, '#a78bfa', 800, 'right');
    const donutX = 220;
    const donutY = 730;
    const donutRadius = 132;
    ctx.beginPath();
    ctx.arc(donutX, donutY, donutRadius, 0, Math.PI * 2);
    ctx.fillStyle = '#ede9fe';
    ctx.fill();
    let startAngle = -Math.PI / 2;
    categoryStats.forEach((category, index) => {
      const slice = categoryTotalKRW > 0 ? (category.spent / categoryTotalKRW) * Math.PI * 2 : 0;
      ctx.beginPath();
      ctx.moveTo(donutX, donutY);
      ctx.arc(donutX, donutY, donutRadius, startAngle, startAngle + slice);
      ctx.closePath();
      ctx.fillStyle = categoryColors[index % categoryColors.length];
      ctx.fill();
      startAngle += slice;
    });
    ctx.beginPath();
    ctx.arc(donutX, donutY, 82, 0, Math.PI * 2);
    ctx.fillStyle = '#ffffff';
    ctx.fill();
    drawText(`${categoryStats.length}개`, donutX, donutY + 2, 22, '#5b21b6', 900, 'center');
    drawText('카테고리', donutX, donutY + 24, 11, '#8b7bb5', 800, 'center');
    if (categoryStats.length === 0) drawText('기록 없음', 220, 875, 12, '#94a3b8', 800, 'center');
    categoryStats.forEach((category, index) => {
      const y = 602 + index * categoryRowHeight;
      const percentage = categoryTotalKRW ? (category.spent / categoryTotalKRW) * 100 : 0;
      ctx.fillStyle = categoryColors[index % categoryColors.length];
      ctx.beginPath();
      ctx.arc(390, y - 4, 6, 0, Math.PI * 2);
      ctx.fill();
      drawText(`${category.emoji} ${truncate(category.label, 18)}`, 407, y, 12, '#475569', 800);
      drawText(`${percentage.toFixed(1)}%`, 682, y, 12, '#6d28d9', 900, 'right');
      drawText(formatKRW(category.spent), 682, y + 17, 10, '#94a3b8', 700, 'right');
    });

    drawCard(740, 520, 420, analysisPanelHeight, '#ffffff', '#e9d5ff');
    drawText('결제 수단별 지출', 768, 562, 16, '#5b21b6', 900);
    drawText('총액 비교', 1132, 562, 11, '#a78bfa', 800, 'right');
    const paymentTotal = paymentStats.reduce((sum, payment) => sum + payment.amount, 0) || 1;
    paymentStats.forEach((payment, index) => {
      const y = 612 + index * 78;
      const percentage = payment.amount / paymentTotal * 100;
      drawText(payment.label, 768, y, 12, '#475569', 800);
      drawText(formatKRW(payment.amount), 1132, y, 12, '#475569', 900, 'right');
      roundedRect(768, y + 14, 364, 9, 5);
      ctx.fillStyle = '#f1f5f9';
      ctx.fill();
      roundedRect(768, y + 14, Math.max(3, 364 * percentage / 100), 9, 5);
      ctx.fillStyle = paymentColors[payment.key];
      ctx.fill();
      drawText(`${percentage.toFixed(1)}%`, 768, y + 45, 10, paymentColors[payment.key], 800);
    });

    drawCard(40, dailyPanelY, 1120, dailyPanelHeight, '#ffffff', '#e9d5ff');
    drawText('일차별 지출', 68, dailyPanelY + 42, 16, '#5b21b6', 900);
    drawText('여행 흐름을 한눈에 확인', 1132, dailyPanelY + 42, 11, '#a78bfa', 800, 'right');
    const maxDailyAmount = Math.max(...dailyStats.map(([, amount]) => amount), 1);
    dailyStats.forEach(([day, amount], index) => {
      const y = dailyPanelY + 82 + index * dailyRowHeight;
      const label = Number(day) === 0 ? '여행 전 준비' : `${day}일차`;
      drawText(label, 68, y, 11, '#64748b', 800);
      roundedRect(180, y - 10, 730, 10, 5);
      ctx.fillStyle = '#f1f5f9';
      ctx.fill();
      roundedRect(180, y - 10, Math.max(8, 730 * amount / maxDailyAmount), 10, 5);
      ctx.fillStyle = '#8b5cf6';
      ctx.fill();
      drawText(formatKRW(amount), 1132, y, 11, '#6d28d9', 900, 'right');
    });
    if (dailyStats.length === 0) drawText('아직 기록된 지출이 없습니다.', 600, dailyPanelY + 85, 12, '#94a3b8', 800, 'center');
    drawText(`${BRAND_NAME_KO} · ${statisticsNotice || "저장된 원화 금액을 우선 표시합니다."}`, 600, footerY, 11, '#94a3b8', 700, 'center');

    const saveImage = (blob) => {
      if (!blob) return;
      const fileName = `${(activeTrip.name || 'travel-plan').replace(/[^\w가-힣-]+/g, '_')}-expense-statistics.png`;
      saveBlobAsFile(blob, fileName);
      setModalConfig({ type: 'success', title: '통계 이미지 저장 완료', message: '현재 지출 통계를 PNG 이미지로 저장했습니다.' });
      setShowCustomModal(true);
    };
    if (canvas.toBlob) canvas.toBlob(saveImage, 'image/png');
    else saveImage(dataUrlToBlob(canvas.toDataURL('image/png')));
  };

  const renderTravelChecklist = () => {
    const checklist = Array.isArray(activeTrip?.checklist) ? activeTrip.checklist : getDefaultChecklist();
    return (
      <section className="travel-checklist-card" aria-label="여행 준비 체크리스트">
        <header>
          <h3>여행 준비 체크리스트</h3>
          <span>{checklist.filter(item => item.checked).length}/{checklist.length} 완료</span>
        </header>
        {checklist.map(item => (
          <TripChecklistItem key={item.id} item={item} readOnly={isReadOnlyTrip} onToggle={toggleChecklistItem} />
        ))}
        {!isReadOnlyTrip && <form onSubmit={event => { event.preventDefault(); addChecklistItem(); }}>
          <input value={checklistDraft} onChange={event => setChecklistDraft(event.target.value)}
            aria-label="준비물 추가" placeholder="준비물 추가" maxLength={120} />
          <button type="submit" disabled={!checklistDraft.trim()}>추가</button>
        </form>}
      </section>
    );
  };

  const renderBudgetStatisticsPanel = () => {
    const paymentLabels = EXPENSE_PAYMENT_LABELS;
    const paymentColors = { cash: '#10b981', card: '#2563eb', transfer: '#8b5cf6', unassigned: '#f59e0b' };
    const categoryColors = ['#8b5cf6', '#2563eb', '#10b981', '#f59e0b', '#ef4444', '#ec4899', '#06b6d4', '#64748b'];
    const categoryStats = EXPENSE_CATEGORIES.map(category => ({ ...category, spent: statistics.byCategory[category.value] ?? 0 })).filter(category => category.spent > 0);
    const categoryTotalKRW = categoryStats.reduce((sum, category) => sum + category.spent, 0);
    const paymentStats = Object.entries(paymentLabels).map(([key, label]) => ({ key, label, amount: statistics.byPayment[key] || 0 }));
    const paymentTotalKRW = paymentStats.reduce((sum, payment) => sum + payment.amount, 0) || 1;
    const dailyStats = Object.entries(statistics.byDay).filter(([, amount]) => amount !== null).sort(([first], [second]) => Number(first) - Number(second));
    let categoryCursor = 0;
    const categoryGradient = categoryTotalKRW > 0
      ? `conic-gradient(${categoryStats.map((category, index) => {
        const start = categoryCursor;
        categoryCursor += (category.spent / categoryTotalKRW) * 100;
        return `${categoryColors[index % categoryColors.length]} ${start}% ${categoryCursor}%`;
      }).join(', ')})`
      : '#ede9fe';
    const topCategory = categoryStats.slice().sort((first, second) => second.spent - first.spent)[0];
    const maxDailyAmount = Math.max(...dailyStats.map(([, amount]) => amount), 1);
    return <div className="budget-statistics-panel" aria-labelledby="budget-statistics-title">
      <div className="budget-stats-header">
        <div><span className="budget-stats-eyebrow">Analytics</span><strong id="budget-statistics-title" className="budget-stats-title">지출 통계</strong><span className="budget-stats-description">여행 지출 흐름과 사용 비중을 한눈에 확인하세요.</span></div>
        <button type="button" className="budget-stats-download" onClick={exportBudgetStatisticsAsImage} disabled={!expenses.length} aria-label="지출 통계를 이미지로 저장"><Download size={14} /> 이미지 저장</button>
      </div>
      <div className="budget-stats-hero">
        <div><span className="budget-stats-hero-label">총 지출 · 한화 환산</span><strong className="budget-stats-hero-total">{statisticMoney(statisticsTotal)}</strong><span className="budget-stats-hero-label">여행 중 일평균 {statisticMoney(statistics.averageDailyKRW)} · 1인당 {statisticMoney(statistics.perPersonKRW)} · 하루 1인당 {statisticMoney(statistics.dailyPerPersonKRW)}</span></div>
        <div className="budget-stats-hero-budget"><span className="budget-stats-hero-label">예산 사용률</span><strong>{budgetLimitKRW > 0 ? `${budgetProgress.toFixed(1)}%` : '미설정'}</strong><span className="budget-stats-hero-label">{budgetBalanceLabel}</span></div>
        {budgetLimitKRW > 0 && <div className="budget-stats-progress"><span style={{ width: `${Math.min(100, budgetProgress)}%` }} /></div>}
      </div>
      <div className="budget-stats-kpi-grid">
        <div className="budget-stats-kpi"><span>기록된 지출</span><strong>{expenses.length}건</strong></div>
        <div className="budget-stats-kpi"><span>평균 지출</span><strong>₩{Math.round(statistics.recordedCount ? statistics.totalKRW / statistics.recordedCount : 0).toLocaleString()}</strong></div>
        <div className="budget-stats-kpi"><span>가장 큰 카테고리</span><strong>{topCategory ? `${topCategory.emoji} ${topCategory.label}` : '기록 없음'}</strong></div>
      </div>
      <div className="budget-stats-chart-grid">
        <div className="budget-stats-chart-card">
          <div className="budget-stats-section-heading"><strong>카테고리별 지출 비중</strong><span>원화 환산 기준</span></div>
          <div className="budget-stats-category-layout">
            <div className="budget-stats-donut" data-center={`${categoryStats.length}개`} role="img" aria-label={categoryTotalKRW > 0 ? `카테고리별 지출 비중, 총 ${categoryTotalKRW.toLocaleString()}원` : '기록된 카테고리별 지출 없음'} style={{ background: categoryGradient }} />
            <div className="budget-stats-legend">
              {categoryStats.length === 0 ? <div className="budget-stats-empty">아직 기록된 지출이 없습니다.</div> : categoryStats.map((category, index) => <div className="budget-stats-legend-row" key={`category-stat-${category.value}`}><span className="budget-stats-legend-dot" style={{ background: categoryColors[index % categoryColors.length] }} /><span>{category.emoji} {category.label}</span><strong>{((category.spent / categoryTotalKRW) * 100).toFixed(1)}% <small>{formatExpenseKRW(category.spent)}</small></strong></div>)}
            </div>
          </div>
        </div>
        <div className="budget-stats-chart-card">
          <div className="budget-stats-section-heading"><strong>결제 수단별 지출</strong><span>총액 비교</span></div>
          <div className="budget-stats-payment-list">
            {paymentStats.map(payment => { const percentage = payment.amount / paymentTotalKRW * 100; return <div key={`payment-stat-${payment.key}`}><div className="budget-stats-payment-row"><span className="budget-stats-payment-name"><span className="budget-stats-legend-dot" style={{ background: paymentColors[payment.key] }} />{payment.label}</span><strong>₩{payment.amount.toLocaleString()}</strong></div><div className="budget-stats-bar"><span style={{ width: `${Math.max(payment.amount ? 2 : 0, percentage)}%`, background: paymentColors[payment.key] }} /></div></div>; })}
          </div>
        </div>
      </div>
      <div className="budget-stats-daily-card">
        <div className="budget-stats-section-heading"><strong>일차별 지출</strong><span>여행 흐름</span></div>
        <div className="budget-stats-daily-list">
          {dailyStats.length === 0 ? <div className="budget-stats-empty">아직 기록된 지출이 없습니다.</div> : dailyStats.map(([day, amount]) => <div className="budget-stats-daily-row" key={`day-stat-${day}`}><span>{Number(day) === 0 ? '여행 전 준비' : `${day}일차`}</span><div className="budget-stats-bar"><span style={{ width: `${Math.max(2, (amount / maxDailyAmount) * 100)}%`, background: '#8b5cf6' }} /></div><strong>₩{amount.toLocaleString()}</strong></div>)}
        </div>
      </div>
      <p style={{ margin: '12px 2px 0', color: '#8b7bb5', fontSize: '9px', fontWeight: '700' }}>{statisticsNotice || '저장된 원화 금액을 우선 표시해요.'}</p>
    </div>;
  };

  return (
    <div
      className={`app-container ${!sidebarOpen ? 'sidebar-closed' : ''} ${isReadOnlyTrip ? 'read-only-view' : ''} ${isSplitView ? 'split-view-mode' : ''}`}
      style={{
        height: `${windowSize.height}px`,
        ...(isSplitView ? {
          gridTemplateRows: mobileRootPresentation.mapVisible && !mobileRootPresentation.contentVisible
            ? `${windowSize.height}px 0px`
            : mobileRootPresentation.split
            ? getSplitViewGridRows({ height: windowSize.height, position: splitPanePosition, dragOffset })
            : `0px ${windowSize.height}px`
        } : {})
      }}
    >
      
      {/* MAP SEARCH BAR */}
      {showSearchBar && (
      <div className="search-bar-container" style={{ 
        position: 'fixed', 
        top: '20px', 
        left: '50%', 
        transform: 'translateX(-50%)', 
        zIndex: 3000, 
        width: 'calc(100% - 32px)', 
        maxWidth: '448px',
        pointerEvents: 'none'
      }}>
        <div className="search-bar-inner" style={{ 
          backgroundColor: 'rgba(255,255,255,0.95)', 
          backdropFilter: 'blur(20px)',
          borderRadius: '24px', 
          display: 'flex', 
          padding: '8px', 
          boxShadow: '0 20px 50px rgba(0,0,0,0.15)', 
          alignItems: 'center',
          border: '1px solid rgba(255,255,255,0.8)',
          pointerEvents: 'auto'
        }}>
           <div style={{ flex: 1, padding: '0 16px', display: 'flex', alignItems: 'center', height: '48px' }}>
             <div style={{ width: '100%', position: 'relative' }}>
               <input
                  type="text"
                  className="search-input"
                  value={searchInput}
                  onChange={(e) => {
                    const nextValue = e.target.value;
                    setSearchInput(nextValue);
                    setSearchQuery(nextValue);
                    setSearchResult(null);
                    requestPlaceSuggestions(nextValue);
                  }}
                  onKeyDown={(e) => {
                    if (e.key === "Escape") setPlaceSuggestions([]);
                    if (e.key === "Enter") { e.preventDefault(); setPlaceSuggestions([]); handleSearchSubmit(); }
                  }}
                  onBlur={() => {
                    suggestionRequestRef.current += 1;
                    setPlaceSuggestions([]);
                  }}
                  aria-label="장소 또는 주소 검색"
                  placeholder="어디로 떠나시나요?"
                  autoComplete="off"
                  style={{
                    width: '100%',
                    height: '48px',
                    lineHeight: 'normal',
                    background: 'transparent',
                    border: 'none',
                    outline: 'none',
                    fontSize: '16px',
                    fontWeight: 'bold',
                    color: '#1f2937',
                    padding: 0,
                    margin: 0,
                    display: 'block'
                  }}
               />
               {placeSuggestions.length > 0 && (
                 <div role="listbox" aria-label="장소 검색 제안" className="search-suggestions">
                   {placeSuggestions.map((suggestion, index) => {
                     const prediction = suggestion.placePrediction;
                     const primary = getFormattableText(prediction?.mainText) || getFormattableText(prediction?.text) || '장소';
                     const secondary = getFormattableText(prediction?.secondaryText);
                     return (
                       <button
                         type="button"
                         role="option"
                         key={`place-suggestion-${index}`}
                         onMouseDown={(event) => event.preventDefault()}
                         onClick={() => selectPlaceSuggestion(suggestion)}
                         className="search-suggestion-item"
                       >
                         <MapPin size={16} aria-hidden="true" />
                         <span>
                           <strong>{primary}</strong>
                           {secondary && <small>{secondary}</small>}
                         </span>
                       </button>
                     );
                   })}
                 </div>
               )}
             </div>
           </div>
           <button type="button" onClick={handleSearchSubmit} aria-label="장소 검색" style={{ width: '48px', height: '48px', backgroundColor: '#2563eb', color: 'white', borderRadius: '16px', border: 'none', cursor: 'pointer', display: 'flex', alignItems: 'center', justifyContent: 'center', boxShadow: '0 4px 12px rgba(37, 99, 235, 0.3)' }}>
             <Search size={20} />
           </button>
        </div>
      </div>
      )}

      {/* SIDEBAR UI */}
      <aside 
        className={`sidebar-container ${!sidebarOpen ? 'closed' : ''} ${isDragging ? 'dragging' : ''}`}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerEnd}
        onPointerCancel={onPointerEnd}
        style={{
          height: isSplitView
            ? '100%'
            : windowSize.width < 768
            ? `${windowSize.height - (sheetMode === 'full' ? mobileSheetTop : 0)}px`
            : undefined,
          transform: isSplitView
            ? 'none'
            : windowSize.width < 768
            ? `translateY(${mobileSheetPosition}px)`
            : (sidebarOpen ? `translateY(${dragOffset}px)` : `translateY(calc(100% - 60px + ${dragOffset}px))`)
        }}
      >
        <div 
        role="button"
        tabIndex={0}
        aria-label={isSplitView ? '지도와 일정 경계 드래그' : sheetMode === 'full' ? '일정 패널 줄이기' : '일정 패널 크게 보기'}
        onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); e.currentTarget.click(); } }}
          className="drag-handle" 
          onClick={() => {
            if (isSplitView) return;
            if (windowSize.width < 768) {
              if (sheetMode === 'collapsed') {
                setSheetMode('half');
              } else if (sheetMode === 'half') {
                setSheetMode('full');
              } else {
                setSheetMode('half');
              }
            } else {
              setSidebarOpen(!sidebarOpen);
            }
          }}
          style={{ cursor: isSplitView ? 'ns-resize' : 'pointer' }}
        >
          {splitSaveStatusPlacement === 'divider' && (
            <span className="split-save-status" style={{ color: saveStatusColor }} role="status" aria-live="polite">
              {saveStatusLabel}
            </span>
          )}
        </div>

        <div
          className="sidebar-scroll-region"
          ref={sidebarScrollRegionRef}
          onScroll={splitViewScrollContainer === 'sidebar' ? handleSidebarScroll : undefined}
        >
          {/* Header */}
          <div className={"sidebar-header " + (isMobileHeaderHidden ? "mobile-header-hidden" : "")} style={{ padding: viewMode === 'trips' ? '14px 32px' : '24px 32px', borderBottom: '1px solid #f3f4f6', backgroundColor: 'white', userSelect: 'none' }}>
            {/* Row 1: Logo & Auth */}
            <div className={`sidebar-brand-auth-row${viewMode === 'trips' ? ' sidebar-brand-auth-row--with-actions' : ''}`}>
              <div className="sidebar-brand-copy">
                <h1 style={{ fontSize: '24px', fontWeight: '900', color: '#111827', margin: 0, letterSpacing: '-0.05em' }}>{BRAND_NAME_KO}</h1>
                <p style={{ fontSize: '9px', fontWeight: '800', color: '#2563eb', textTransform: 'uppercase', letterSpacing: '0.15em', margin: '2px 0 0 0' }}>여행 일정 플래너</p>
              </div>
              {viewMode === 'trips' && (
                <TripHomeActions
                  onCreateNewTrip={createNewTrip}
                  onCreateAiPlan={() => setShowPasteModal(true)}
                  onJoinTrip={session?.user?.id ? () => setTeamSource({ actor: session.user.id }) : openJoinTripModal}
                  session={session}
                  onSignOut={signOut}
                  onLogin={() => openAuthModal('login')}
                  deferredInstallPrompt={deferredInstallPrompt}
                  onInstallApp={installPwa}
                />
              )}
              {viewMode !== 'trips' && <div className="sidebar-auth-actions" style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                {session ? (
                  <div style={{ display: 'flex', alignItems: 'center', gap: '5px' }}>
                    <button onClick={signOut} style={{ background: '#f3f4f6', border: 'none', color: '#6b7280', fontWeight: '800', fontSize: '10px', cursor: 'pointer', padding: '8px 10px', borderRadius: '10px' }}>로그아웃</button>
                  </div>
                ) : (
                  <button onClick={() => openAuthModal('login')} style={{ background: 'white', border: '1px solid #e5e7eb', color: '#4b5563', padding: '8px 12px', borderRadius: '10px', fontWeight: '800', fontSize: '10px', cursor: 'pointer', boxShadow: '0 1px 2px rgba(0,0,0,0.05)', display: 'flex', alignItems: 'center', gap: '4px' }}>
                    <Lock size={12} />
                    로그인 / 회원가입
                  </button>
                )}
              </div>}
            </div>

            {!isOnline && (
              <div className="offline-banner" role="status">
                <WifiOff size={14} aria-hidden="true" />
                <span>오프라인 모드 · 변경사항은 이 기기에 먼저 저장됩니다.</span>
              </div>
            )}
            {isReadOnlyTrip && (
              <div className="shared-read-only-banner" role="status">
                <LockKeyhole size={14} aria-hidden="true" />
                <span>공유 일정 읽기 전용</span>
                {readOnlySharedTrip?.shareMode === 'collaborative' && (
                  <button type="button" disabled={isJoiningTrip} onClick={() => {
                    setJoinTripCode(readOnlySharedTrip.sharedId);
                    setShowJoinTripModal(true);
                  }}>공동 편집 참여</button>
                )}
                <button type="button" onClick={() => leaveSharedPreview()}>내 여행으로</button>
              </div>
            )}
            {sharedViewError && !isReadOnlyTrip && (
              <div className="shared-read-only-error" role="alert">
                <Link2 size={14} aria-hidden="true" />
                <span>{sharedViewError}</span>
              </div>
            )}

            {/* Row 2: Navigation Tabs & Share Actions */}
            <div className="sidebar-top-actions" style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
              <div style={{ display: 'flex', gap: '6px', paddingRight: '12px', borderRight: '1px solid #f3f4f6' }}>
                <button 
                  onClick={() => { setIsMobileHeaderHidden(false); setMobileRootTab('trips'); setViewMode('trips'); updateTabSnapshot('trips', { viewMode: 'trips', activeTripId }); }}
                  style={{ width: '40px', height: '40px', borderRadius: '12px', border: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: '0.2s', backgroundColor: viewMode === 'trips' ? '#8b5cf6' : '#f3f4f6', color: viewMode === 'trips' ? 'white' : '#9ca3af' }}
                  aria-label="내 여행" title="내 여행"
                >
                  <Plane size={18} />
                </button>
                <button 
                  onClick={openFavorites}
                  style={{ width: '40px', height: '40px', borderRadius: '12px', border: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: '0.2s', backgroundColor: viewMode === 'favorites' ? '#ef4444' : '#f3f4f6', color: viewMode === 'favorites' ? 'white' : '#9ca3af' }}
                  aria-label="저장한 장소" title="저장한 장소"
                >
                  <Heart size={18} fill={viewMode === 'favorites' ? "currentColor" : "none"} />
                </button>
              </div>

              {activeTripId && (
                <div style={{ display: 'flex', gap: '6px', alignItems: 'center', flex: 1 }}>
                  <button 
                    onClick={() => openItinerary()}
                    style={{ width: '40px', height: '40px', borderRadius: '12px', border: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: '0.2s', backgroundColor: viewMode === 'itinerary' ? '#2563eb' : '#f3f4f6', color: viewMode === 'itinerary' ? 'white' : '#9ca3af' }}
                    aria-label="내 일정" title="내 일정"
                  >
                    <Calendar size={18} />
                  </button>
                  <button 
                    onClick={openBudget}
                    style={{ width: '40px', height: '40px', padding: 0, borderRadius: '12px', border: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: '0.2s', backgroundColor: viewMode === 'budget' ? '#10b981' : '#f3f4f6', color: viewMode === 'budget' ? 'white' : '#64748b' }}
                    aria-label="예산·지출" title="예산·지출"
                  >
                    <Wallet size={18} />
                  </button>
                  <button
                    onClick={() => openTravelMemory()}
                    style={{ width: '40px', height: '40px', padding: 0, borderRadius: '12px', border: 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: '0.2s', backgroundColor: viewMode === 'memory' ? '#0ea5e9' : '#f3f4f6', color: viewMode === 'memory' ? 'white' : '#64748b' }}
                    aria-label="여행 기록" title="여행 기록"
                  >
                    <FileText size={18} />
                  </button>
                  
                  {/* Unified Invite Action */}
                  <div style={{ marginLeft: 'auto', display: 'flex', alignItems: 'center', gap: '6px' }}>
                    <button 
                      onClick={() => activeTrip?.sharedId ? copySharedTripLink(activeTrip.sharedId, activeTrip.id) : shareTrip(activeTrip.id)}
                      style={{ height: '40px', padding: '0 12px', backgroundColor: activeTrip?.sharedId ? '#f3f4f6' : '#f5f3ff', borderRadius: '12px', border: 'none', cursor: 'pointer', display: 'flex', alignItems: 'center', gap: '6px', fontSize: '11px', color: activeTrip?.sharedId ? '#6b7280' : '#8b5cf6', fontWeight: '900' }}
                      title={activeTrip?.sharedId ? "공유 링크 복사" : "친구 초대하기"}
                    >
                      {copiedId === activeTrip?.id ? <Check size={14} color="#10b981" /> : (activeTrip?.sharedId ? <Users size={14} /> : <Share2 size={14} />)}
                      {copiedId === activeTrip?.id ? "복사됨" : (activeTrip?.sharedId ? (isCollaborativeCopy(activeTrip) ? "공동 편집본" : "공유 중") : "초대")}
                    </button>
                    {canManageLink(activeTrip) && (
                      <button type="button" className="trip-stop-sharing"
                        onClick={() => confirmStopSharingTrip(activeTrip)}
                        title="공유 링크와 서버 사본 삭제" aria-label="현재 일정 공유 해제">
                        <X size={15} aria-hidden="true" />
                      </button>
                    )}
                  </div>
                </div>
              )}
              </div>
            </div>

          {/* List Content */}
          <div
            className="sidebar-list-content"
            ref={sidebarListContentRef}
            onScroll={splitViewScrollContainer === 'list' ? handleSidebarScroll : undefined}
            style={{
            flex: 1,
            overflowY: 'auto', 
            padding: '24px 32px',
            msOverflowStyle: 'none',
            scrollbarWidth: 'none'
          }}>
            <style>{`
              div::-webkit-scrollbar { display: none; }
            `}</style>

            {!isReadOnlyTrip && pendingShares.length > 0 && (
              <SharedEditNotices trips={pendingShares} online={isOnline} resolve={resolveLinkEdit} />
            )}
            {shouldShowMobileContextBar({ isBottomNavigationViewport, viewMode }) && (
              <div className="mobile-context-bar">
                <button
                  type="button"
                  className="mobile-context-back"
                  onClick={() => handleBottomNavigationSelect('trips')}
                  aria-label="내 여행 목록으로 돌아가기"
                >
                  <ChevronRight size={16} aria-hidden="true" />
                </button>
                <div className="mobile-context-copy">
                  <small>{tripDisplayTitle(activeTrip) || '내 여행'}</small>
                  <strong>{viewMode === 'itinerary' ? '내 일정' : viewMode === 'budget' ? '예산 및 지출' : '여행 기록'}</strong>
                </div>
              </div>
            )}
            
            {/* --- TRIPS MODE --- */}
            {viewMode === 'trips' && (
              <>
                <div style={{ marginBottom: '16px' }}>
                  <h2 className="menu-section-title" style={{ marginBottom: '12px' }}>내 여행</h2>
                </div>

                {(trips || []).length === 0 ? (
                  <div style={{ padding: '60px 20px', border: '2px dashed #f3f4f6', borderRadius: '24px', textAlign: 'center' }}>
                    <Plane size={48} color="#e5e7eb" style={{ margin: '0 auto 16px auto' }} />
                    <p style={{ fontSize: '12px', color: '#9ca3af', fontWeight: '700', textTransform: 'uppercase', letterSpacing: '0.1em', margin: 0 }}>아직 계획된 여행이 없습니다</p>
                    <p style={{ fontSize: "12px", color: "#64748b", fontWeight: "600", margin: "8px 0 0", lineHeight: 1.6 }}>
                      {!actorID && !allowLegacyGuestStorage(localStorage)
                        ? '계정 자료는 로그인 후 확인하세요. 누구의 것인지 확인할 수 없는 이전 자료는 이 기기에 그대로 두고 목록에서 숨겼습니다.'
                        : '새 여행을 만들고 장소를 검색해 일정에 추가해 보세요.'}
                    </p>
                  </div>
                ) : (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
                    {tripGroups.map(group => (
                      <section key={group.key} className={`trip-status-group is-${group.key}`} aria-label={group.label}>
                        <h3>{group.label}</h3>
                        {group.trips.map(trip => (
                      <div 
                        key={trip.id} 
                        onClick={() => openItinerary(trip.id)}
                        style={{ padding: '24px', backgroundColor: activeTripId === trip.id ? '#f5f3ff' : 'white', border: activeTripId === trip.id ? '2px solid #ddd6fe' : '1px solid #f3f4f6', borderRadius: '20px', cursor: 'pointer', transition: '0.2s', boxShadow: '0 2px 8px rgba(0,0,0,0.02)' }}
                      >
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '16px' }}>
                          {editingTripId === trip.id && !showEditTripModal ? (
                            <div 
                              onClick={(e) => e.stopPropagation()} 
                              style={{ display: 'flex', flexDirection: 'column', gap: '8px', width: '100%' }}
                            >
                              <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                                <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
                                  <div style={{ flex: '1 1 140px', display: 'flex', flexDirection: 'column', gap: '4px' }}>
                                    <label style={{ fontSize: '10px', fontWeight: '900', color: '#9ca3af' }}>국가</label>
                                    <select 
                                      value={editTripData.country}
                                      onChange={(e) => setEditTripData({ ...editTripData, country: e.target.value, currency: countryToCurrency[e.target.value] || 'KRW' })}
                                      style={{ width: '100%', padding: '10px', border: '1px solid #e5e7eb', borderRadius: '10px', fontSize: '14px', fontWeight: '700', outline: 'none', boxSizing: 'border-box' }}
                                    >
                                      <option value="">나라 선택</option>
                                      <option value="대한민국">대한민국</option>
                                      {COUNTRY_OPTIONS
                                        .filter(c => c !== "대한민국")
                                        .map(c => (
                                          <option key={c} value={c}>{c}</option>
                                      ))}
                                    </select>
                                  </div>
                                  <div style={{ flex: '1 1 140px', display: 'flex', flexDirection: 'column', gap: '4px' }}>
                                    <label style={{ fontSize: '10px', fontWeight: '900', color: '#9ca3af' }}>여행 이름</label>
                                    <input 
                                      type="text" 
                                      value={editTripData.name} 
                                      onChange={(e) => setEditTripData({ ...editTripData, name: e.target.value })}
                                      placeholder="여행 이름"
                                      style={{ width: '100%', padding: '10px', border: '1px solid #e5e7eb', borderRadius: '10px', fontSize: '14px', fontWeight: '700', outline: 'none', boxSizing: 'border-box' }}
                                    />
                                  </div>
                                </div>
                                <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
                                  <div style={{ flex: '1 1 140px', display: 'flex', flexDirection: 'column', gap: '4px' }}>
                                    <label style={{ fontSize: '10px', fontWeight: '900', color: '#9ca3af' }}>시작일</label>
                                    <input 
                                      type="date" 
                                      value={editTripData.startDate} 
                                      onChange={(e) => setEditTripData({ ...editTripData, startDate: e.target.value })}
                                      style={{ width: '100%', padding: '10px', border: '1px solid #e5e7eb', borderRadius: '10px', fontSize: '14px', fontWeight: '700', outline: 'none', boxSizing: 'border-box' }}
                                    />
                                  </div>
                                  <div style={{ flex: '1 1 140px', display: 'flex', flexDirection: 'column', gap: '4px' }}>
                                    <label style={{ fontSize: '10px', fontWeight: '900', color: '#9ca3af' }}>종료일</label>
                                    <input 
                                      type="date" 
                                      value={editTripData.endDate} 
                                      onChange={(e) => setEditTripData({ ...editTripData, endDate: e.target.value })}
                                      style={{ width: '100%', padding: '10px', border: '1px solid #e5e7eb', borderRadius: '10px', fontSize: '14px', fontWeight: '700', outline: 'none', boxSizing: 'border-box' }}
                                    />
                                  </div>
                                </div>
                              </div>
                              <button 
                                onClick={(e) => { e.stopPropagation(); saveRenameTrip(trip.id); }}
                                style={{ padding: '12px', backgroundColor: '#8b5cf6', color: 'white', border: 'none', borderRadius: '12px', fontWeight: '900', cursor: 'pointer', marginTop: '8px', boxShadow: '0 4px 12px rgba(139, 92, 246, 0.2)' }}
                              >
                                여행 정보 저장
                              </button>
                            </div>
                          ) : (
                            <div className="trip-list-heading">
                              <h3 title={tripDisplayTitle(trip)}>{tripDisplayTitle(trip)}</h3>
                              <div className="trip-list-tools">
                                <div style={{ display: 'flex', flexDirection: 'column', gap: '1px', borderRight: '1px solid #f3f4f6', paddingRight: '8px' }}>
                                  <button 
                                    type="button"
                                    aria-label={`${trip.name} 목록에서 위로 이동`}
                                    title="여행을 위로 이동"
                                    onClick={(e) => { e.stopPropagation(); moveTrip(trip.id, 'up'); }}
                                    style={{ background: 'none', border: 'none', color: (trips || []).indexOf(trip) === 0 ? '#f3f4f6' : '#cbd5e1', cursor: (trips || []).indexOf(trip) === 0 ? 'default' : 'pointer', padding: '1px', display: 'flex' }}
                                    disabled={(trips || []).indexOf(trip) === 0}
                                  >
                                    <ChevronUp size={14} />
                                  </button>
                                  <button 
                                    type="button"
                                    aria-label={`${trip.name} 목록에서 아래로 이동`}
                                    title="여행을 아래로 이동"
                                    onClick={(e) => { e.stopPropagation(); moveTrip(trip.id, 'down'); }}
                                    style={{ background: 'none', border: 'none', color: (trips || []).indexOf(trip) === (trips || []).length - 1 ? '#f3f4f6' : '#cbd5e1', cursor: (trips || []).indexOf(trip) === (trips || []).length - 1 ? 'default' : 'pointer', padding: '1px', display: 'flex' }}
                                    disabled={(trips || []).indexOf(trip) === (trips || []).length - 1}
                                  >
                                    <ChevronDown size={14} />
                                  </button>
                                </div>

                                <div style={{ display: 'flex', gap: '4px' }}>
                                  <button 
                                    type="button"
                                    aria-label={trip.sharedId ? `${trip.name} 공유 링크 복사` : `${trip.name} 친구 초대`}
                                    onClick={(e) => { e.stopPropagation(); trip.sharedId ? copySharedTripLink(trip.sharedId, trip.id) : shareTrip(trip.id); }}
                                    style={{ width: '36px', height: '36px', borderRadius: '10px', border: 'none', backgroundColor: trip.sharedId ? '#f3f4f6' : '#f5f3ff', color: trip.sharedId ? '#6b7280' : '#8b5cf6', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: 'all 0.2s' }}
                                    title={trip.sharedId ? "공유 링크 복사" : "친구 초대하기"}
                                  >
                                    {copiedId === trip.id ? <Check size={16} color="#10b981" /> : <Share2 size={16} />}
                                  </button>
                                  <button
                                    type="button"
                                    onClick={(e) => { e.stopPropagation(); duplicateTrip(trip); }}
                                    style={{ width: "36px", height: "36px", borderRadius: "10px", border: "none", backgroundColor: "#f8fafc", color: "#64748b", display: "flex", alignItems: "center", justifyContent: "center", cursor: "pointer", transition: "all 0.2s" }}
                                    title="여행 복제"
                                    aria-label="여행 복제"
                                  >
                                    <Copy size={16} />
                                  </button>
                                  <button
                                    type="button"
                                    aria-label={`${trip.name} 여행 정보 수정`}
                                    onClick={(e) => { e.stopPropagation(); startRenameTrip(trip); }}
                                    style={{ width: '36px', height: '36px', borderRadius: '10px', border: 'none', backgroundColor: '#f8fafc', color: '#64748b', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: 'all 0.2s' }}
                                    title="여행 정보 수정"
                                  >
                                    <Edit2 size={16} />
                                  </button>
                                  <button 
                                    type="button"
                                    aria-label={`${trip.name} 여행 삭제`}
                                    onClick={(e) => handleInlineDelete(e, `trip-${trip.id}`, () => deleteTrip(trip.id))}
                                    style={{ 
                                      minWidth: confirmDeleteId === `trip-${trip.id}` ? '60px' : '36px', 
                                      height: '36px', 
                                      borderRadius: '10px', 
                                      border: 'none', 
                                      backgroundColor: confirmDeleteId === `trip-${trip.id}` ? '#ef4444' : '#fff5f5', 
                                      color: confirmDeleteId === `trip-${trip.id}` ? 'white' : '#f87171', 
                                      display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer', transition: 'all 0.2s',
                                      fontSize: '11px', fontWeight: '800'
                                    }}
                                    title="여행 삭제"
                                  >
                                    {confirmDeleteId === `trip-${trip.id}` ? '확인' : <Trash2 size={16} />}
                                  </button>
                                </div>
                              </div>
                            </div>
                          )}
                        </div>
                        {canManageLink(trip) && (
                          <div className="trip-link-status">
                            <span><Link2 size={14} aria-hidden="true" />링크로 일정 공유 중</span>
                            <button type="button" className="trip-stop-sharing" aria-label={`${trip.name} 공유 해제`}
                              onClick={event => { event.stopPropagation(); confirmStopSharingTrip(trip); }}>
                              공유 해제
                            </button>
                          </div>
                        )}
                        <div style={{ display: 'flex', gap: '12px', fontSize: '11px', fontWeight: '800', color: '#6b7280', flexWrap: 'wrap' }}>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '4px', whiteSpace: 'nowrap' }}>
                              <Calendar size={13} color="#9ca3af" /> 
                              {trip.startDate ? (
                                <>
                                  <span style={{ color: '#111827' }}>{trip.startDate} ~ {trip.endDate}</span>
                                  <span style={{ color: '#9ca3af', marginLeft: '4px' }}>({(trip.itinerary || []).length}일차)</span>
                                </>
                              ) : (
                                <span style={{ color: '#111827' }}>{(trip.itinerary || []).length}일차</span>
                              )}
                            </div>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '4px', whiteSpace: 'nowrap' }}>
                              <Wallet size={13} color="#9ca3af" /> 
                              <span style={{ color: '#111827' }}>총 지출 ₩ {(trip.expenses || []).reduce((sum, e) => sum + (getExpenseAmountKRW(e, trip.budgetSettings ?? {}) ?? 0), 0).toLocaleString()}</span>
                            </div>
                        </div>
                        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '12px', flexWrap: 'wrap', marginTop: '18px', paddingTop: '14px', borderTop: '1px solid #f1f5f9' }}>
                            <span style={{ color: '#94a3b8', fontSize: '11px', fontWeight: '800' }}>{(trip.itinerary || []).reduce((sum, day) => sum + (day.items || []).length, 0)}개 일정</span>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                              <button
                                type="button"
                                onClick={(event) => { event.stopPropagation(); openItinerary(trip.id); }}
                                style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', padding: '9px 12px', border: 'none', borderRadius: '10px', backgroundColor: '#eff6ff', color: '#2563eb', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}
                              >
                                <Calendar size={14} /> 일정 보기
                              </button>
                              <button
                                type="button"
                                onClick={(event) => { event.stopPropagation(); openTravelMemory(trip.id); }}
                                style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', padding: '9px 12px', border: 'none', borderRadius: '10px', backgroundColor: '#f0f9ff', color: '#0284c7', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}
                              >
                                <FileText size={14} /> 여행 기록
                              </button>
                            </div>
                        </div>
                      </div>
                        ))}
                      </section>
                    ))}
                  </div>
                )}
              </>
            )}

            {/* --- FAVORITES MODE --- */}
            {viewMode === 'favorites' && (
              <>
                {!savedPlacesMaps && !window.google?.maps?.places?.Place && savedPlaceEntries.some(({ place }) => getSavedPlacePresentation(place).lookupID) && (
                  <Suspense fallback={null}>
                    <LazySavedPlacesMapLoader onLoad={setSavedPlacesMaps} />
                  </Suspense>
                )}
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '20px' }}>
                  <h2 className="menu-section-title">저장한 장소</h2>
                </div>
                {Object.keys(groupedFavorites).length === 0 ? (
                  <div style={{ padding: '40px 20px', border: '2px dashed #fecaca', borderRadius: '16px', textAlign: 'center' }}>
                    <Heart size={36} color="#fca5a5" style={{ margin: '0 auto 12px auto' }} />
                    <p style={{ fontSize: '12px', color: '#9ca3af', fontWeight: '700', textTransform: 'uppercase', letterSpacing: '0.1em', margin: 0 }}>저장한 장소가 없습니다</p>
                  </div>
                ) : (
                  Object.entries(groupedFavorites).map(([country, regionGroups]) => {
                    const countryPlaces = Object.values(regionGroups).flat();
                    return (
                      <div key={`country-${country}`} style={{ marginBottom: '20px' }}>
                        <button
                          type="button"
                          aria-expanded={Boolean(expandedCountries[country])}
                          onClick={() => toggleCountry(country)}
                          style={{ width: '100%', display: 'flex', alignItems: 'center', justifyContent: 'space-between', padding: '16px 20px', backgroundColor: '#fef2f2', border: 'none', borderRadius: '16px', cursor: 'pointer', marginBottom: '12px', textAlign: 'left', font: 'inherit' }}
                        >
                          <span style={{ fontSize: '16px', fontWeight: '900', color: '#ef4444', margin: 0 }}>{country}</span>
                          <span style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                            <span style={{ fontSize: '12px', fontWeight: '800', color: '#f87171' }}>{countryPlaces.length} 장소</span>
                            <ChevronRight size={18} color="#f87171" style={{ transform: expandedCountries[country] ? 'rotate(90deg)' : 'rotate(0deg)', transition: '0.2s' }} />
                          </span>
                        </button>

                        {expandedCountries[country] && (
                          <div style={{ paddingLeft: '12px', borderLeft: '2px solid #fecaca', marginLeft: '20px', display: 'flex', flexDirection: 'column', gap: '10px' }}>
                            {Object.entries(regionGroups).map(([region, places]) => {
                              const regionKey = `${country}::${region}`;
                              return (
                                <div key={`region-${regionKey}`}>
                                  <button
                                    type="button"
                                    aria-expanded={Boolean(expandedRegions[regionKey])}
                                    onClick={() => toggleRegion(country, region)}
                                    style={{ width: '100%', display: 'flex', alignItems: 'center', justifyContent: 'space-between', padding: '12px 14px', backgroundColor: '#fff7f7', border: '1px solid #fee2e2', borderRadius: '12px', cursor: 'pointer', textAlign: 'left', font: 'inherit' }}
                                  >
                                    <span style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
                                      <MapPin size={14} color="#f87171" style={{ flexShrink: 0 }} />
                                      <span style={{ fontSize: '13px', fontWeight: '900', color: '#b91c1c', margin: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{region}</span>
                                    </span>
                                    <span style={{ display: 'flex', alignItems: 'center', gap: '8px', flexShrink: 0 }}>
                                      <span style={{ fontSize: '11px', fontWeight: '800', color: '#f87171' }}>{places.length} 장소</span>
                                      <ChevronRight size={16} color="#f87171" style={{ transform: expandedRegions[regionKey] ? 'rotate(90deg)' : 'rotate(0deg)', transition: '0.2s' }} />
                                    </span>
                                  </button>

                                  {expandedRegions[regionKey] && (
                                    <div style={{ display: 'flex', flexDirection: 'column', gap: '8px', padding: '8px 0 0 8px' }}>
                                      {places.map((entry, index) => (
                                        <SavedPlaceRow
                                          key={`fav-list-${entry.place.id ?? getGooglePlaceID(entry.place) ?? index}`}
                                          entry={entry}
                                          maps={savedPlacesMaps || window.google?.maps}
                                          selected={selectedFavorite === entry.place}
                                          onOpen={() => openMemoryPlace({ ...entry.place, name: entry.name, address: entry.address })}
                                          onSchedule={trips.length > 0 && !isReadOnlyTrip ? startSchedulingSavedPlace : undefined}
                                          onRemove={() => saveFavorites(favorites.filter(favorite => favorite !== entry.place))}
                                        />
                                      ))}
                                    </div>
                                  )}
                                </div>
                              );
                            })}
                          </div>
                        )}
                      </div>
                    );
                  })
                )}
              </>
            )}

            {/* --- ITINERARY MODE --- */}
            {viewMode === 'itinerary' && (
              <>
                <div className="itinerary-section-header">
                  <ItineraryRouteSettings settings={mapRouteSettings} onChange={handleMapRouteSettingsChange}
                    routeState={mapRoadRoutes} showFullRoute={showFullRoute} onShowFullRouteChange={setShowFullRoute}
                    isReserve={!showFullRoute && activeDay === 'reserve'} hasSelectedDay={Boolean(activeDay)} isMobile={isBottomNavigationViewport} />
                  <div style={{ 
                    flex: '1 1 auto',
                    minWidth: 0,
                    display: 'flex', 
                    gap: '10px', 
                    alignItems: 'center', 
                    overflowX: 'auto', 
                    msOverflowStyle: 'none', 
                    scrollbarWidth: 'none',
                    paddingBottom: '4px' // 여백을 주어 그림자가 잘리지 않게 함
                  }}>
                    <style>{`
                      div::-webkit-scrollbar { display: none; }
                    `}</style>
                    <button
                        className="read-only-hide"
                        onClick={toggleTripReminders}
                        type="button"
                        aria-label="일정 알림 설정"
                        title="출발 전 알림 설정"
                        style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px', fontWeight: '800', color: activeTrip?.reminders?.enabled ? '#b45309' : '#64748b', backgroundColor: activeTrip?.reminders?.enabled ? '#fef3c7' : '#f8fafc', padding: '8px 12px', borderRadius: '14px', border: 'none', cursor: 'pointer', whiteSpace: 'nowrap' }}
                      >
                        <Bell size={14} /> {activeTrip?.reminders?.enabled ? '알림 켜짐' : '알림 설정'}
                    </button>
                    <button
                      onClick={() => exportTripAsIcal(activeTrip)}
                      type="button"
                      aria-label="캘린더 파일 내보내기"
                      title="Google Calendar/iCal 내보내기"
                      style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px', fontWeight: '800', color: '#2563eb', backgroundColor: '#eff6ff', padding: '8px 12px', borderRadius: '14px', border: 'none', cursor: 'pointer', whiteSpace: 'nowrap' }}
                    >
                      <Calendar size={14} /> 캘린더
                    </button>
                    <button
                      className="read-only-hide"
                      onClick={addDay} 
                      style={{ 
                        display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px', fontWeight: '800', 
                        color: '#2563eb', backgroundColor: '#eff6ff', padding: '8px 12px', borderRadius: '14px', 
                        border: 'none', cursor: 'pointer', whiteSpace: 'nowrap', transition: 'all 0.2s'
                      }}
                      onMouseOver={(e) => e.currentTarget.style.backgroundColor = '#dbeafe'}
                      onMouseOut={(e) => e.currentTarget.style.backgroundColor = '#eff6ff'}
                    >
                      <PlusCircle size={14} /> 일차 추가
                    </button>
                    <button
                      onClick={() => exportTripBackupAsJson(activeTrip)}
                      type="button"
                      aria-label="여행 데이터 백업 내보내기"
                      title={isReadOnlyTrip ? '공유 일정만 백업' : '일정·지출·예산이 포함된 여행 데이터 백업'}
                      style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px', fontWeight: '800', color: '#64748b', backgroundColor: '#f8fafc', padding: '8px 12px', borderRadius: '14px', border: 'none', cursor: 'pointer', whiteSpace: 'nowrap' }}
                    >
                      <Download size={14} /> 데이터 백업
                    </button>
                    <button
                      className="read-only-hide"
                      onClick={handleUploadJson}
                      type="button"
                      aria-label="여행 데이터 백업 복원"
                      title="백업 JSON 파일에서 여행 데이터 복원"
                      style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px', fontWeight: '800', color: '#64748b', backgroundColor: '#f8fafc', padding: '8px 12px', borderRadius: '14px', border: 'none', cursor: 'pointer', whiteSpace: 'nowrap' }}
                    >
                      <Upload size={14} /> 백업 복원
                    </button>
                </div>
                </div>

                <div className="itinerary-view-filters" role="group" aria-label="일정 목록 보기">
                  {[{ value: null, label: '전체' }, { value: 'reserve', label: '예비 목록' },
                    ...itineraryDayNumbers.map(day => ({ value: day, label: `${day}일차` }))
                  ].map(option => <button type="button" key={option.value ?? 'all'}
                    aria-pressed={option.value === visibleItineraryDay}
                    onClick={() => {
                      setItineraryFilter(option.value);
                      setActiveDay(option.value);
                      setShowFullRoute(false);
                      setSelectedPlace(null);
                    }}>{option.label}</button>)}
                </div>

                <p className="itinerary-read-only-note"><LockKeyhole size={13} style={{ verticalAlign: '-2px', marginRight: '4px' }} />읽기 전용입니다. 일정과 예비 장소만 표시됩니다.</p>

                {todayItinerarySummary && (
                  <div className="today-next-card" style={{ marginBottom: '18px', padding: '16px 18px', borderRadius: '18px', background: 'linear-gradient(135deg, #eff6ff, #f8fafc)', border: '1px solid #dbeafe' }}>
                    <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '10px' }}>
                      <strong style={{ color: '#1d4ed8', fontSize: '13px' }}>오늘의 일정</strong>
                      {todayItinerarySummary.status === 'ongoing' && <span style={{ color: '#2563eb', fontSize: '11px', fontWeight: '900' }}>{todayItinerarySummary.day}일차</span>}
                    </div>
                    {todayItinerarySummary.status !== 'ongoing' ? (
                      <p style={{ margin: '8px 0 0', color: '#64748b', fontSize: '12px', fontWeight: '700' }}>오늘 날짜에 해당하는 여행 일정이 없습니다.</p>
                    ) : (
                      <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', marginTop: '8px' }}>
                        {todayItinerarySummary.currentItem && <span style={{ padding: '7px 9px', background: 'white', borderRadius: '10px', color: '#475569', fontSize: '11px', fontWeight: '800' }}>진행/지난 · {todayItinerarySummary.currentItem.displayName || todayItinerarySummary.currentItem.name}</span>}
                        {todayItinerarySummary.nextItem ? <span style={{ padding: '7px 9px', background: '#2563eb', borderRadius: '10px', color: 'white', fontSize: '11px', fontWeight: '800' }}>다음 · {todayItinerarySummary.nextItem.time} {todayItinerarySummary.nextItem.displayName || todayItinerarySummary.nextItem.name}</span> : <span style={{ padding: '7px 9px', background: 'white', borderRadius: '10px', color: '#64748b', fontSize: '11px', fontWeight: '800' }}>오늘 일정이 끝났어요.</span>}
                      </div>
                    )}
                  </div>
                )}

                <div className="itinerary-tools" style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap', marginBottom: '18px' }}>
                  <button type="button" className="read-only-hide" onClick={() => { setIsBulkMoveMode(mode => !mode); setSelectedItineraryItems([]); }} style={{ padding: '8px 11px', border: 'none', borderRadius: '12px', background: isBulkMoveMode ? '#dbeafe' : '#f8fafc', color: '#2563eb', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>{isBulkMoveMode ? '일괄 이동 닫기' : '일정 일괄 이동'}</button>
                  <button type="button" className="read-only-hide" onClick={() => setShowChecklist(show => !show)} style={{ padding: '8px 11px', border: 'none', borderRadius: '12px', background: showChecklist ? '#dcfce7' : '#f8fafc', color: '#15803d', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>여행 준비 체크리스트</button>
                  {undoStack.length > 0 && <button type="button" className="read-only-hide" onClick={undoLastChange} style={{ padding: '8px 11px', border: 'none', borderRadius: '12px', background: '#fff7ed', color: '#c2410c', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>실행 취소</button>}
                </div>

                {isBulkMoveMode && (
                  <div className="bulk-move-toolbar" style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap', padding: '12px', marginBottom: '18px', background: '#f8fbff', border: '1px solid #bfdbfe', borderRadius: '14px' }}>
                    <span style={{ color: '#1d4ed8', fontSize: '11px', fontWeight: '900' }}>{selectedItineraryItems.length}개 선택</span>
                    <select value={bulkMoveTargetDay === 'reserve' ? 'reserve' : String(bulkMoveTargetDay)} onChange={(event) => setBulkMoveTargetDay(event.target.value === 'reserve' ? 'reserve' : Number(event.target.value))} aria-label="선택 일정 이동 대상" style={{ padding: '8px 10px', border: '1px solid #bfdbfe', borderRadius: '9px', background: 'white', color: '#1d4ed8', fontSize: '11px', fontWeight: '800' }}>
                      <option value="reserve">예비 목록으로 이동</option>
                      {itinerary.map(dayPlan => <option key={`bulk-day-${dayPlan.day}`} value={String(parseDay(dayPlan.day))}>{parseDay(dayPlan.day)}일차로 이동</option>)}
                    </select>
                    <button type="button" onClick={moveSelectedItineraryItems} disabled={selectedItineraryItems.length === 0} style={{ padding: '8px 11px', border: 'none', borderRadius: '9px', background: selectedItineraryItems.length ? '#2563eb' : '#cbd5e1', color: 'white', fontSize: '11px', fontWeight: '900', cursor: selectedItineraryItems.length ? 'pointer' : 'default' }}>이동</button>
                  </div>
                )}

                {showChecklist && renderTravelChecklist()}

                {(visibleItineraryDay === null || visibleItineraryDay === 'reserve') &&
                <section className="itinerary-reserve-card">
                  <h3>
                    <button type="button" className="itinerary-reserve-header" aria-pressed={activeDay === 'reserve'}
                      onClick={() => setActiveDay('reserve')}>
                      <Star size={16} aria-hidden="true" /> 예비 목록
                      <span>{reserveItems.length} 장소</span>
                    </button>
                  </h3>
                  <div className="itinerary-day-items">
                    {reserveItems.length === 0 ? (
                      <div className="itinerary-day-empty">장소 추가 창에서 예비 목록을 선택해 보관할 수 있습니다.</div>
                    ) : (
                      reserveItems.map((item, index) => renderItineraryRow(item, index, reserveItems.length, 'reserve'))
                    )}
                  </div>
                </section>}

                {itinerary.filter(dayPlan => visibleItineraryDay === null || parseDay(dayPlan.day) === visibleItineraryDay
                ).map((dayPlan, dIdx) => (
                  <div 
                    className="itinerary-day-card"
                    key={dayPlan?.day || dIdx} 
                    style={{ 
                      backgroundColor: 'white', 
                      borderRadius: '24px', 
                      border: '1px solid #f3f4f6', 
                      boxShadow: '0 4px 20px rgba(0,0,0,0.03)',
                      overflow: 'hidden',
                      marginBottom: '32px'
                    }}
                  >
                    {/* Day Header */}
                    <div 
                      className="itinerary-day-header"
                      onClick={() => dayPlan?.day && setActiveDay(parseDay(dayPlan.day))}
                      role="button"
                      tabIndex={0}
                      aria-label={`${dayPlan?.day}일차 선택`}
                      onKeyDown={(event) => {
                        if (event.target !== event.currentTarget) return;
                        if ((event.key === 'Enter' || event.key === ' ') && dayPlan?.day) {
                          event.preventDefault();
                          setActiveDay(parseDay(dayPlan.day));
                        }
                      }}
                      style={{ 
                        padding: '20px 24px', 
                        backgroundColor: parseDay(activeDay) === parseDay(dayPlan?.day) ? '#eff6ff' : '#f9fafb', 
                        borderBottom: '1px solid #f3f4f6', 
                        display: 'flex', 
                        justifyContent: 'space-between', 
                        alignItems: 'center',
                        cursor: 'pointer',
                        transition: 'all 0.2s ease'
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                        <div style={{ 
                          width: '40px', 
                          height: '40px', 
                          backgroundColor: parseDay(activeDay) === parseDay(dayPlan?.day) ? '#2563eb' : '#9ca3af', 
                          borderRadius: '12px', 
                          display: 'flex', 
                          alignItems: 'center', 
                          justifyContent: 'center',
                          color: 'white',
                          fontWeight: '900',
                          fontSize: '14px',
                          transition: 'background-color 0.2s'
                        }}>
                          {dayPlan?.day}
                        </div>
                        <div>
                          <h3 style={{ fontSize: '16px', fontWeight: '900', color: '#111827', margin: 0 }}>{dayPlan?.day}일차</h3>
                          <p style={{ fontSize: '12px', fontWeight: '700', color: parseDay(activeDay) === parseDay(dayPlan?.day) ? '#3b82f6' : '#9ca3af', margin: 0 }}>
                            {getActualDateForDay(activeTrip?.startDate, dayPlan?.day)}
                          </p>
                        </div>
                      </div>
                      <div className="itinerary-day-header-actions">
                        {!isReadOnlyTrip && <button
                          type="button"
                          className="itinerary-nearby-sort-button read-only-hide"
                          aria-label={`${dayPlan?.day}일차 가까운 순 정렬`}
                          title="첫 장소를 유지하고 가까운 순으로 정렬하기"
                          onClick={event => { event.stopPropagation(); previewNearbyOrder(dayPlan); }}
                        ><Route size={14} aria-hidden="true" />가까운 순 정렬</button>}
                        <span style={{ fontSize: '11px', fontWeight: '900', color: parseDay(activeDay) === parseDay(dayPlan?.day) ? '#3b82f6' : '#9ca3af', backgroundColor: parseDay(activeDay) === parseDay(dayPlan?.day) ? '#dbeafe' : '#f3f4f6', padding: '4px 10px', borderRadius: '8px' }}>
                          {(dayPlan?.items || []).length} 장소
                        </span>
                        <button
                            className="read-only-hide"
                            type="button"
                            aria-label={`${dayPlan?.day}일차 삭제`}
                            title="이 일차 삭제"
                            onClick={(event) => { event.stopPropagation(); handleInlineDelete(event, `day-${dayPlan?.day}`, () => deleteDay(dayPlan?.day)); }}
                            style={{ width: '32px', height: '32px', display: 'flex', alignItems: 'center', justifyContent: 'center', border: 'none', borderRadius: '10px', backgroundColor: confirmDeleteId === `day-${dayPlan?.day}` ? '#ef4444' : '#fff5f5', color: confirmDeleteId === `day-${dayPlan?.day}` ? 'white' : '#f87171', cursor: 'pointer' }}
                          >
                            {confirmDeleteId === `day-${dayPlan?.day}` ? '확인' : <Trash2 size={14} />}
                        </button>
                      </div>
                    </div>

                    {dayPlan.orderMode === 'distance' && <p className="itinerary-distance-order-note" role="status">가까운 순 정렬이 적용됐습니다. 도착 시간을 직접 변경하면 시간순으로 정렬됩니다.</p>}
                    {lodgingForDate(getLodgings(activeTrip), tripDayDate(activeTrip?.startDate, parseDay(dayPlan?.day))).map(({ lodging, checkIn, checkOut, overnight }) => (
                      <div className="lodging-day-summary" key={`lodging-${lodging.id}`}>
                        🏨 {lodging.name} · {[checkOut && '체크아웃', checkIn && '체크인', overnight && '숙박'].filter(Boolean).join(' · ')}
                        {lodging.address && <span> · {lodging.address}</span>}
                      </div>
                    ))}
                    {getDayConflictWarnings(dayPlan).length > 0 && <div className="itinerary-conflict-warning" role="status" style={{ margin: '12px 24px 0', padding: '10px 12px', borderRadius: '12px', background: '#fff7ed', color: '#c2410c', fontSize: '11px', fontWeight: '800' }}>시간·이동 확인: {getDayConflictWarnings(dayPlan)[0]}{getDayConflictWarnings(dayPlan).length > 1 ? ` 외 ${getDayConflictWarnings(dayPlan).length - 1}건` : ''}</div>}

                    <div className="itinerary-day-items">
                      {(!dayPlan?.items || dayPlan.items.length === 0) ? (
                        <div className="itinerary-day-empty">이 날의 일정을 추가해 보세요!</div>
                      ) : (
                        dayPlan.items.map((item, index) => renderItineraryRow(item, index, dayPlan.items.length, dayPlan.day))
                      )}
                    </div>
                  </div>
                ))}
              </>
            )}

            {/* --- TRAVEL MEMORY MODE --- */}
            {viewMode === 'memory' && (
              activeTrip ? (
                <Suspense fallback={<p role="status">여행 기록을 불러오는 중이에요.</p>}>
                  <LazyTravelMemoryPanel
                    key={JSON.stringify([session?.user?.id, activeTrip.id, isReadOnlyTrip])}
                    account={session?.user?.id}
                    trip={activeTrip}
                    readOnly={isReadOnlyTrip}
                    savedPlaces={favorites}
                    onUpdateTrip={updateActiveTrip}
                    onOpenItinerary={openItinerary}
                    onOpenPlace={openMemoryPlace}
                    onOpenManagement={openTripManagement}
                  />
                </Suspense>
              ) : (
                <TripRequiredEmptyState viewMode="memory" onGoToTrips={() => handleBottomNavigationSelect('trips')} />
              )
            )}

            {/* --- BUDGET MODE --- */}
            {viewMode === 'budget' && (
              activeTrip ? (
              <>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '12px', marginBottom: '24px' }}>
                  <div className="budget-trip-context">
                    <h2 className="menu-section-title">예산 및 지출</h2>
                    <p>{tripDisplayTitle(activeTrip)}</p>
                  </div>
                  <button type="button" onClick={() => exportBudgetAsCsv(activeTrip)} aria-label="예산 CSV 내보내기" title="예산 CSV 내보내기" style={{ display: 'flex', alignItems: 'center', gap: '5px', padding: '8px 11px', border: 'none', borderRadius: '12px', backgroundColor: '#ecfdf5', color: '#059669', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}><FileText size={14} /> CSV</button>
                </div>

                {/* Progress Card */}
                <div style={{ backgroundColor: '#ecfdf5', padding: '20px', borderRadius: '16px', marginBottom: '24px' }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-end', marginBottom: '12px' }}>
                    <div>
                      <p style={{ fontSize: '10px', fontWeight: '800', color: '#059669', textTransform: 'uppercase', margin: '0 0 4px 0' }}>총 지출 (한화 환산)</p>
                      <h3 style={{ fontSize: '24px', fontWeight: '900', color: '#064e3b', margin: 0 }}>₩ {totalSpentKRW.toLocaleString()}</h3>
                    </div>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: '8px', alignItems: 'flex-end' }}>
                      <div style={{ textAlign: 'right' }}>
                        <p style={{ fontSize: '10px', fontWeight: '800', color: '#34d399', textTransform: 'uppercase', margin: '0 0 4px 0' }}>예산 한도</p>
                        <strong style={{ fontSize: 14, color: '#064e3b' }}>{budgetLimitKRW ? formatExpenseKRW(budgetLimitKRW) : '미설정'}</strong>
                      </div>
                    </div>
                  </div>
                  <div className="budget-spend-summary-grid">
                    <div className="budget-spend-summary-item">
                      <span>한화로 입력한 지출</span>
                      <strong>₩{krwSpent.toLocaleString()}</strong>
                    </div>
                    {localCurrencyTotals.length > 0 ? localCurrencyTotals.map(([currency, amount]) => (
                      <div className="budget-spend-summary-item" key={`summary-currency-${currency}`}>
                        <span>{getCurrencyNameKO(currency)} ({currency})</span>
                        <div className="budget-spend-summary-values">
                          <strong>{getCurrencySymbol(currency)}{amount.toLocaleString()}</strong>
                          <small>₩{(expenseKRWTotalsByCurrency[currency] || 0).toLocaleString()}</small>
                        </div>
                      </div>
                    )) : (
                      <div className="budget-spend-summary-item budget-spend-summary-empty">
                        <span>현지 통화 지출</span>
                        <strong>기록 없음</strong>
                      </div>
                    )}
                  </div>
                  {budgetLimitKRW > 0 && <div className="expense-budget-progress" role="progressbar" aria-label="예산 사용률"
                    aria-valuenow={Math.min(100, budgetProgress)} aria-valuetext={`${budgetProgress.toFixed(1)}% 사용`}>
                    <span style={{ width: `${Math.min(100, budgetProgress)}%`, background: budgetProgress > 100 ? '#dc2626' : undefined }} />
                  </div>}
                  <p className="expense-budget-balance">
                    {budgetLimitKRW > 0 && `${budgetProgress.toFixed(1)}% 사용 · `}{budgetBalanceLabel}
                    {localBudgetBalance && ` · ${localBudgetBalance}`}
                  </p>
                  {fixedBudgetRates?.date && budgetLimitKRW > 0 && <p className="expense-conversion-notice">남은 예산은 예산 기준 환율 · {fixedBudgetRates.date} 기준이에요.</p>}
                  {expenseConversionNotice && <p className="expense-conversion-notice">{expenseConversionNotice}</p>}
                </div>

                {!isReadOnlyTrip && <button type="button" className="expense-primary-button expense-add-cta"
                  onClick={() => setAddingExpense(true)}><Plus size={18} aria-hidden="true" />지출 추가</button>}

                <div role="tablist" aria-label="예산 및 지출 설정 메뉴" style={{ display: 'flex', gap: '7px', flexWrap: 'wrap', marginBottom: '18px' }}>
                  {budgetPanelItems.map(panel => {
                    const isActive = budgetPanel === panel.key;
                    return <button key={`budget-panel-${panel.key}`} type="button" role="tab" aria-selected={isActive} onClick={() => setBudgetPanel(isActive ? null : panel.key)} style={{ padding: '8px 11px', border: isActive ? `1px solid ${panel.activeColor}` : '1px solid transparent', borderRadius: '12px', background: isActive ? panel.activeBackground : '#f8fafc', color: isActive ? panel.activeColor : '#64748b', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>{panel.label}</button>;
                  })}
                  {undoStack.length > 0 && <button type="button" className="read-only-hide" onClick={undoLastChange} style={{ padding: '8px 11px', border: '1px solid transparent', borderRadius: '12px', background: '#fff7ed', color: '#c2410c', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>실행 취소</button>}
                </div>

                {budgetPanel === 'exchange' && (
                  <div className="budget-settings-panel" style={{ padding: '14px 16px', marginBottom: '18px', border: '1px solid #bfdbfe', borderRadius: '16px', background: '#f8fbff' }}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', gap: '8px', alignItems: 'center', marginBottom: '10px' }}><strong style={{ color: '#1d4ed8', fontSize: '13px' }}>환율 기준일·수동 환율</strong><span style={{ color: '#64748b', fontSize: '10px', fontWeight: '700' }}>{budgetSettings.exchangeRateSource || exchangeRateInfo.source} · {budgetSettings.exchangeRateReferenceDate || exchangeRateInfo.date || '오늘'}</span></div>
                    <p style={{ margin: '0 0 10px', color: '#64748b', fontSize: '10px', lineHeight: 1.5 }}>1 외화가 몇 원인지 입력하면 새 지출과 저장된 환산값이 없는 지출에 우선 적용돼요.</p>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                      {expenseCurrencyChoices.filter(code => code !== 'KRW').map(code => {
                        const manualValue = budgetSettings.exchangeRates?.[code]?.krwPerUnit ?? '';
                        return <label key={`manual-rate-${code}`} style={{ display: 'flex', alignItems: 'center', gap: '8px', color: '#334155', fontSize: '11px', fontWeight: '800' }}><span style={{ minWidth: '70px' }}>{getCurrencySymbol(code)} {code}</span><input type="number" min="0" step="any" value={manualValue} onChange={(event) => saveBudgetSettings({ ...budgetSettings, exchangeRates: { ...(budgetSettings.exchangeRates || {}), [code]: { krwPerUnit: event.target.value === '' ? '' : Number(event.target.value) } }, exchangeRateSource: '수동 환율', exchangeRateReferenceDate: formatLocalDate(new Date()) })} placeholder={getEffectiveExchangeRate(code, exchangeRates, {}) ? `자동 ${getEffectiveExchangeRate(code, exchangeRates, {}).toLocaleString()}원` : '예: 18.5'} style={{ flex: 1, minWidth: 0, padding: '8px 9px', border: '1px solid #dbeafe', borderRadius: '9px', background: 'white' }} /><span style={{ color: '#64748b', fontSize: '10px' }}>원/1단위</span></label>;
                      })}
                    </div>
                  </div>
                )}

                {budgetPanel === 'category' && (
                  <div className="budget-settings-panel" style={{ padding: '14px 16px', marginBottom: '18px', border: '1px solid #fde68a', borderRadius: '16px', background: '#fffbeb' }}>
                    <strong style={{ color: '#92400e', fontSize: '13px' }}>예산 설정</strong>
                    <fieldset className="expense-budget-settings" disabled={isReadOnlyTrip}>
                      <legend>전체 예산 한도</legend>
                      <ExpenseChoiceGroup options={[{ value: 'direct', label: '직접 설정' }, { value: 'categories', label: '카테고리 합산' }]}
                        value={budgetSettings.budgetLimitMode === 'categories' ? 'categories' : 'direct'}
                        onChange={budgetLimitMode => saveBudgetSettings({ ...budgetSettings, budgetLimitMode })}
                        ariaLabel="예산 한도 설정 방식" />
                      {budgetSettings.budgetLimitMode === 'categories'
                        ? <strong>{formatExpenseKRW(budgetLimitKRW)}</strong>
                        : <label>예산 한도 (원)<input type="number" min="0" step="1" inputMode="numeric"
                          value={budgetSettings.limitKRW || ''} placeholder="한도 없음"
                          onChange={event => saveBudgetSettings({ ...budgetSettings, limitKRW: Number(event.target.value) || 0 })} /></label>}
                    </fieldset>
                    <fieldset className="expense-budget-settings expense-budget-rate" disabled={isReadOnlyTrip}>
                      <legend>예산 기준 환율</legend>
                      {fixedBudgetRates ? (
                        <p>고정 기준일 {fixedBudgetRates.date}{budgetCurrency !== 'KRW' && budgetCurrencyRate
                          ? ` · 1 ${budgetCurrency} = ₩${budgetCurrencyRate.toLocaleString('ko-KR', { maximumFractionDigits: 6 })}` : ''}</p>
                      ) : (
                        <p>{budgetCurrency !== 'KRW' && liveBudgetCurrencyRate
                          ? `현재 환율 · 1 ${budgetCurrency} = ₩${liveBudgetCurrencyRate.toLocaleString('ko-KR', { maximumFractionDigits: 6 })}`
                          : '현재 환율에서 고정할 수 있는 통화를 확인합니다.'}</p>
                      )}
                      <small>예산 사용액과 잔액에 적용돼요. 지출에 기록한 원화 금액은 그대로 정산돼요.</small>
                      <div className="expense-budget-rate-actions">
                        <button type="button" disabled={!hasLockableBudgetRate}
                          onClick={() => saveBudgetSettings({ ...budgetSettings, budgetExchangeRates: lockableBudgetRates })}>
                          {fixedBudgetRates ? '현재 환율로 갱신' : '현재 환율 고정'}
                        </button>
                        {fixedBudgetRates && <button type="button"
                          onClick={() => saveBudgetSettings({ ...budgetSettings, budgetExchangeRates: null })}>고정 해제</button>}
                      </div>
                    </fieldset>
                    <strong style={{ color: '#92400e', fontSize: '13px' }}>카테고리별 예산</strong>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: '8px', marginTop: '10px' }}>
                      {categoryBudgetEntries.map(category => <label key={`category-budget-${category.value}`} style={{ display: 'flex', alignItems: 'center', gap: '8px', color: '#334155', fontSize: '11px', fontWeight: '800' }}><span style={{ flex: 1 }}>{category.emoji} {category.label} <small style={{ color: '#94a3b8' }}>사용 ₩{category.spent.toLocaleString()}</small></span><span>₩</span><input type="number" min="0" step="1" disabled={isReadOnlyTrip} value={category.budget || ''} onChange={(event) => saveBudgetSettings({ ...budgetSettings, categoryBudgets: { ...(budgetSettings.categoryBudgets || {}), [category.value]: event.target.value === '' ? 0 : Number(event.target.value) } })} placeholder="한도 없음" style={{ width: '104px', padding: '8px 9px', border: '1px solid #fde68a', borderRadius: '9px', background: 'white' }} /></label>)}
                    </div>
                  </div>
                )}

                {budgetPanel === 'cash' && renderCashReconciliationPanel()}
                {budgetPanel === 'settlement' && renderSettlementPanel()}
                {budgetPanel === 'exchange' && renderCurrencyManagerPanel()}
                {budgetPanel === 'stats' && <>
                  {renderBudgetStatisticsPanel()}
                  {!isReadOnlyTrip && <>
                    <button type="button" className="budget-stats-download expense-comparison-toggle"
                      aria-expanded={showExpenseComparison} onClick={() => setShowExpenseComparison(show => !show)}>
                      여행별 지출 비교 {showExpenseComparison ? <ChevronUp size={14} aria-hidden="true" /> : <ChevronDown size={14} aria-hidden="true" />}
                    </button>
                    {showExpenseComparison && (
                      <Suspense fallback={<p role="status">지출 비교를 불러오는 중이에요.</p>}>
                        <LazyExpenseComparison trips={tripGroups.flatMap(group => group.trips)} activeTripId={activeTripId} />
                      </Suspense>
                    )}
                  </>}
                </>}

                <div className="expense-list-header">
                  <h3>지출 내역</h3>
                  <ExpenseChoiceGroup options={[{ value: 'standard', label: '기본' }, { value: 'compact', label: '압축' }]}
                    value={compactExpenses ? 'compact' : 'standard'} onChange={value => setCompactExpenses(value === 'compact')}
                    ariaLabel="지출 목록 보기" />
                </div>
                {/* Expenses List */}
                <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
                  {expenses.length === 0 ? (
                    <div style={{ padding: '32px 20px', border: '2px dashed #e5e7eb', borderRadius: '16px', textAlign: 'center' }}>
                      <p style={{ fontSize: '11px', color: '#d1d5db', fontWeight: '800', textTransform: 'uppercase', letterSpacing: '0.1em', margin: 0 }}>기록된 지출이 없습니다</p>
                    </div>
                  ) : (
                    expenseGroups.map(({ day: dayNum, rows: dayExpenses }) => {
                      const daySubtotalKRW = dayExpenses.reduce((sum, expense) => sum + (getExpenseAmountKRW(expense) ?? 0), 0);
                      const dayCurrencyTotals = dayExpenses.reduce((totals, expense) => {
                        const currency = expense.currency || 'KRW';
                        const amount = Number(expense.amount) || 0;
                        totals[currency] = (totals[currency] || 0) + amount;
                        return totals;
                      }, {});
                      const daySubtotalCurrencies = Object.entries(dayCurrencyTotals)
                        .filter(([, amount]) => amount > 0)
                        .sort(([currency]) => currency === 'KRW' ? -1 : 0);
                      
                      return (
                        <div key={`exp-day-${dayNum}`} style={{ marginBottom: '16px' }}>
                          <div className="expense-day-heading" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '10px', marginBottom: '8px' }}>
                            <h4 style={{ flex: 1, minWidth: 0, fontSize: '10px', fontWeight: '900', color: '#9ca3af', textTransform: 'uppercase', margin: 0 }}>
                              {dayNum === 0 ? '여행 전 준비' : `${dayNum}일차 ${activeTrip?.startDate ? `(${getActualDateForDay(activeTrip.startDate, dayNum)})` : ''}`}
                            </h4>
                            <div className="expense-subtotal-summary">
                              <strong>소계 ₩{daySubtotalKRW.toLocaleString()}</strong>
                              {daySubtotalCurrencies.length > 0 && (
                                <span className="expense-subtotal-breakdown">
                                  {daySubtotalCurrencies.map(([currency, amount], index) => (
                                    <React.Fragment key={`subtotal-${dayNum}-${currency}`}>
                                      {index > 0 ? ' + ' : ''}
                                      {currency === 'KRW' ? '원화 ' : index === 0 ? '현지 ' : ''}
                                      {getCurrencySymbol(currency)}{amount.toLocaleString()}
                                    </React.Fragment>
                                  ))}
                                </span>
                              )}
                            </div>
                          </div>
                          <div className={`expense-records${compactExpenses ? ' is-compact' : ''}`}>
                            {dayExpenses.map(exp => {
                              const localAmount = Number(exp.amount) || 0;
                              const amountKRW = getExpenseAmountKRW(exp);
                              const expenseCurrency = exp.currency || 'KRW';
                              const expenseSplit = normalizeExpenseParticipants(exp, settlementParticipants);
                              const payerName = settlementParticipants.find(person => person.id === expenseSplit.payerId)?.name || '나';
                              const sharedParticipantNames = expenseSplit.participantIds
                                .map(participantId => settlementParticipants.find(person => person.id === participantId)?.name)
                                .filter(Boolean);

                              const prep = dayNum === 0 ? getPreparationLabel(exp.preTripExpenseLabel) : '';
                              return (
                                <article key={exp.id} className="expense-record">
                                  <div className="expense-record-text">
                                    <h5 title={exp.desc}>{getExpenseCategoryEmoji(exp.category)} {exp.desc || getExpenseCategoryLabel(exp.category)}</h5>
                                    <p className="expense-record-meta">
                                      {[getExpenseCategoryLabel(exp.category), prep, exp.time, getPaymentMethodLabel(exp.paymentMethod)].filter(Boolean).join(' · ')}
                                    </p>
                                    {!compactExpenses && <p className="expense-participant-summary">지출자 {payerName} · 함께 사용 {sharedParticipantNames.join(', ')}</p>}
                                    {!compactExpenses && exp.memo && <p className="expense-record-meta">{exp.memo}</p>}
                                  </div>
                                  <div className="expense-record-amount">
                                    <strong>{expenseCurrency === 'KRW' ? formatExpenseKRW(amountKRW) : `${localAmount.toLocaleString('ko-KR')} ${expenseCurrency}`}</strong>
                                    {expenseCurrency !== 'KRW' && <span>{formatExpenseKRW(amountKRW)}</span>}
                                  </div>
                                  {!isReadOnlyTrip && <button type="button" className="expense-record-menu"
                                    aria-label={`${exp.desc} 지출 작업`} aria-haspopup="dialog"
                                    onClick={() => setExpenseAction(exp.id)}>…</button>}
                                </article>
                              );
                            })}
                          </div>
                        </div>
                      );
                    })
                  )}
                </div>

                {budgetPanel === '__legacy_bottom_panels_disabled__' && (<>
                {/* Legacy bottom panels kept out of the layout; the same controls are now in the top menu. */}
                {/* Cash Reconciliation */}
                <div className="cash-reconciliation-card" style={{ padding: '16px', backgroundColor: '#fffaf0', border: '1px solid #fde68a', borderRadius: '16px', marginTop: '24px', marginBottom: '16px' }}>
                  <button
                    type="button"
                    className="cash-reconciliation-toggle"
                    onClick={() => setBudgetPanel(panel => panel === 'cash' ? null : 'cash')}
                    aria-expanded={budgetPanel === 'cash'}
                    aria-controls="cash-reconciliation-panel"
                  >
                    <span>
                      <strong className="cash-reconciliation-toggle-title">현금 정산</strong>
                      <span className="cash-reconciliation-toggle-description">환전·인출한 금액과 현금 지출을 비교해 잔액을 확인하세요.</span>
                    </span>
                    <span className={`cash-reconciliation-status-chip${cashDifference === null ? ' is-pending' : cashDifference === 0 ? ' is-matched' : ' is-mismatch'}`}>
                      {cashDifference === null ? '입력 필요' : cashDifference === 0 ? '정산 일치' : '확인 필요'}
                      <ChevronDown size={15} className={budgetPanel === 'cash' ? 'is-open' : ''} aria-hidden="true" />
                    </span>
                  </button>

                  {budgetPanel === 'cash' && (
                    <div id="cash-reconciliation-panel" className="cash-reconciliation-panel">
                      <div className="cash-reconciliation-panel-heading">
                        <span>정산 통화</span>
                        <select
                          value={cashLedgerCurrency}
                          onChange={(e) => { const wallet = cashWallets.find(candidate => candidate.currency === e.target.value); setCashWalletId(wallet?.id || null); saveBudgetSettings({ ...budgetSettings, cashLedgerCurrency: e.target.value }); }}
                          aria-label="현금 정산 통화"
                        >
                          {cashCurrencyChoices.map(code => (
                            <option key={`cash-ledger-currency-${code}`} value={code}>
                              {getCurrencySymbol(code)} {getCurrencyNameKO(code)} ({code})
                            </option>
                          ))}
                        </select>
                      </div>

                      {renderCashWalletControls()}

                      {activeCashWalletId && <label style={{ display: 'block', marginBottom: '12px', color: '#92400e', fontSize: '10px', fontWeight: '900' }}>지갑 이름
                        <input type="text" value={cashLedger.name || ''} onChange={(event) => updateCashLedger({ name: event.target.value })} placeholder="예: 지갑 1" style={{ width: '100%', boxSizing: 'border-box', marginTop: '6px', padding: '9px 10px', border: '1px solid #fde68a', borderRadius: '9px', background: 'white' }} />
                      </label>}

                      <div className="cash-reconciliation-fields">
                        <div className="expense-form-field">
                          <label className="expense-form-label" htmlFor="cash-initial-input">여행 전 환전·인출</label>
                          <div className="expense-form-amount-control cash-reconciliation-input">
                            <span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span>
                            <input id="cash-initial-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.initial ?? ''} onChange={(e) => updateCashLedger({ initial: e.target.value })} placeholder="0" aria-label={`여행 전 환전·인출 금액(${cashLedgerCurrency})`} />
                          </div>
                        </div>
                        <div className="expense-form-field">
                          <label className="expense-form-label" htmlFor="cash-additional-input">추가 환전·인출</label>
                          <div className="expense-form-amount-control cash-reconciliation-input">
                            <span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span>
                            <input id="cash-additional-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.additional ?? ''} onChange={(e) => updateCashLedger({ additional: e.target.value })} placeholder="0" aria-label={`추가 환전·인출 금액(${cashLedgerCurrency})`} />
                          </div>
                        </div>
                        <div className="expense-form-field">
                          <label className="expense-form-label" htmlFor="cash-actual-input">실제 남은 현금</label>
                          <div className="expense-form-amount-control cash-reconciliation-input">
                            <span aria-hidden="true">{getCurrencySymbol(cashLedgerCurrency)}</span>
                            <input id="cash-actual-input" type="number" min="0" step="any" inputMode="decimal" value={cashLedger.actualRemaining ?? ''} onChange={(e) => updateCashLedger({ actualRemaining: e.target.value })} placeholder="확인 후 입력" aria-label={`실제 남은 현금(${cashLedgerCurrency})`} />
                          </div>
                        </div>
                      </div>

                      <div className="cash-reconciliation-summary">
                        <div><span>현금 사용</span><strong>{getCurrencySymbol(cashLedgerCurrency)}{cashUsedAmount.toLocaleString()}</strong></div>
                        <div><span>예상 잔액</span><strong>{getCurrencySymbol(cashLedgerCurrency)}{expectedCashBalance.toLocaleString()}</strong></div>
                        <div className={cashDifference === null ? '' : cashDifference === 0 ? 'is-matched' : 'is-mismatch'}>
                          <span>차이</span>
                          <strong>{cashDifference === null ? '실제 잔액 입력 필요' : `${cashDifference >= 0 ? '+' : ''}${getCurrencySymbol(cashLedgerCurrency)}${cashDifference.toLocaleString()}`}</strong>
                        </div>
                      </div>

                      <p className={`cash-reconciliation-status${cashDifference === 0 ? ' is-matched' : cashDifference !== null ? ' is-mismatch' : ''}`} role="status" aria-live="polite">
                        {cashDifference === null
                          ? '실제 남은 현금을 입력하면 예상 잔액과 비교할 수 있어요.'
                          : cashDifference === 0
                            ? '정산 일치 · 입력한 현금과 예상 잔액이 같습니다.'
                            : `확인 필요 · 실제 잔액이 예상보다 ${getCurrencySymbol(cashLedgerCurrency)}${Math.abs(cashDifference).toLocaleString()} ${cashDifference > 0 ? '많습니다.' : '적습니다.'}`}
                      </p>
                      {unassignedPaymentCount > 0 && (
                        <p className="cash-reconciliation-note">결제 수단이 지정된 현금 지출만 현금 사용액에 반영됩니다. 아직 결제 수단이 없는 지출 {unassignedPaymentCount}건이 있습니다.</p>
                      )}
                    </div>
                  )}
                </div>

                {/* Currency Manager */}
                <div className="currency-manager-card" style={{ padding: '14px 16px', backgroundColor: '#f8fafc', border: '1px solid #e2e8f0', borderRadius: '16px', marginBottom: '20px' }}>
                  <button
                    type="button"
                    className="currency-manager-toggle"
                    onClick={() => setBudgetPanel(panel => panel === 'currency' ? null : 'currency')}
                    aria-expanded={budgetPanel === 'currency'}
                    aria-controls="currency-manager-panel"
                  >
                    <span>
                      <strong className="currency-manager-toggle-title">즐겨찾기 통화</strong>
                      <span className="currency-manager-toggle-description">지출 입력에서 빠르게 선택할 통화를 관리하세요.</span>
                    </span>
                    <span className="currency-manager-count">{(favoriteCurrencies || []).length}개 <ChevronDown size={15} className={budgetPanel === 'currency' ? 'is-open' : ''} aria-hidden="true" /></span>
                  </button>

                  {budgetPanel === 'currency' && (
                    <div id="currency-manager-panel" className="currency-manager-panel">
                      <select
                        value=""
                        onChange={(e) => addFavoriteCurrency(e.target.value)}
                        aria-label="즐겨찾기 통화 추가"
                      >
                        <option value="">＋ 통화 추가</option>
                        {SUPPORTED_CURRENCY_CODES
                          .filter(code => !(favoriteCurrencies || []).includes(code))
                          .map(code => (
                            <option key={`favorite-currency-option-${code}`} value={code}>
                              {getCurrencySymbol(code)} {getCurrencyNameKO(code)} ({code})
                            </option>
                          ))}
                      </select>
                      <div className="currency-manager-chips">
                        {(favoriteCurrencies || []).length === 0 ? (
                          <span>즐겨찾기 통화가 없습니다.</span>
                        ) : (
                          (favoriteCurrencies || []).map(code => (
                            <div key={`favorite-currency-${code}`} className={`currency-manager-chip${expenseCurrencyCode === code ? ' is-selected' : ''}`}>
                              <button type="button" onClick={() => setExpenseInput(current => ({ ...current, currency: code, conversionMode: 'auto', manualAmountKRW: '', manualExchangeRate: '' }))} title={`${getCurrencyNameKO(code)}를 지출 입력 통화로 선택`}>
                                {getCurrencySymbol(code)} {code}
                              </button>
                              <button type="button" onClick={() => removeFavoriteCurrency(code)} aria-label={`${getCurrencyNameKO(code)} 즐겨찾기에서 제거`} title="즐겨찾기에서 제거">×</button>
                            </div>
                          ))
                        )}
                      </div>
                    </div>
                  )}
                </div>
                </>)}
              </>
              ) : (
                <TripRequiredEmptyState viewMode="budget" onGoToTrips={() => handleBottomNavigationSelect('trips')} />
              )
            )}

            {/* --- MORE MODE --- */}
            {viewMode === 'more' && (
              <>
                <div style={{ marginBottom: '20px' }}>
                  <h2 className="menu-section-title" style={{ marginBottom: '8px' }}>더보기</h2>
                  <p style={{ color: '#94a3b8', fontSize: '11px', fontWeight: '700', lineHeight: 1.5 }}>여행 관리와 앱 기능을 한곳에서 확인하세요.</p>
                </div>

                <div className="mobile-more-list">
                  <AccountMoreActions
                    session={session}
                    onSignOut={signOut}
                    onLogin={() => openAuthModal('login')}
                    onDeleteAccount={requestAccountDeletion}
                  />

                  {activeTrip && (
                    <>
                      <button type="button" className="mobile-more-item" onClick={() => openItinerary()}>
                        <span className="mobile-more-item-icon is-blue"><Calendar size={17} /></span>
                        <span className="mobile-more-item-copy">
                          <strong>내 일정</strong>
                          <small>{tripDisplayTitle(activeTrip)}의 일정을 확인하고 편집합니다.</small>
                        </span>
                        <ChevronRight size={16} aria-hidden="true" />
                      </button>
                      {shouldShowMobileMoreTripShortcuts({ isBottomNavigationViewport }) && (
                        <>
                          <button type="button" className="mobile-more-item" onClick={openBudget}>
                            <span className="mobile-more-item-icon is-green"><Wallet size={17} /></span>
                            <span className="mobile-more-item-copy">
                              <strong>예산·지출</strong>
                              <small>지출을 기록하고 동행자별 정산을 확인합니다.</small>
                            </span>
                            <ChevronRight size={16} aria-hidden="true" />
                          </button>
                          <button type="button" className="mobile-more-item" onClick={() => openTravelMemory()}>
                            <span className="mobile-more-item-icon is-sky"><FileText size={17} /></span>
                            <span className="mobile-more-item-copy">
                              <strong>여행 기록</strong>
                              <small>여행 중 남긴 사진과 메모를 모아봅니다.</small>
                            </span>
                            <ChevronRight size={16} aria-hidden="true" />
                          </button>
                        </>
                      )}
                      <button type="button" className="mobile-more-item" aria-expanded={showTripManagement}
                        onClick={() => setShowTripManagement(open => !open)}>
                        <span className="mobile-more-item-icon is-slate"><Clipboard size={17} /></span>
                        <span className="mobile-more-item-copy">
                          <strong>여행 관리</strong>
                          <small>{tripDisplayTitle(activeTrip)} · 준비물, 항공·숙소, 데이터 백업</small>
                        </span>
                        {showTripManagement ? <ChevronDown size={16} aria-hidden="true" /> : <ChevronRight size={16} aria-hidden="true" />}
                      </button>
                      {showTripManagement && (
                        <Suspense fallback={<p role="status">여행 관리를 불러오는 중이에요.</p>}>
                          <LazyTripManagementPanel key={activeTrip.id} trip={activeTrip} readOnly={isReadOnlyTrip} savedPlaces={favorites}
                            onUpdateTrip={updateActiveTrip} onOpenChecklist={() => setShowChecklist(show => !show)}
                            checklist={showChecklist ? renderTravelChecklist() : null}
                            onExportBackup={() => exportTripBackupAsJson(activeTrip)} onRestoreBackup={handleUploadJson} />
                        </Suspense>
                      )}
                    </>
                  )}

                  <a className="mobile-more-item" href="/support.html">
                    <span className="mobile-more-item-icon is-slate"><Link2 size={17} /></span>
                    <span className="mobile-more-item-copy">
                      <strong>비공개 문의 및 약관</strong>
                      <small>문의하고 확인 코드로 답변을 조회합니다.</small>
                    </span>
                    <ChevronRight size={16} aria-hidden="true" />
                  </a>
                </div>
              </>
            )}

            <div className="sidebar-list-end-meta">
              <span style={{ fontSize: "11px", fontWeight: "900", color: "#111827", letterSpacing: "0.05em" }}>{savedPlaceEntries.length} 저장 • {totalSpots} 일정</span>
              <span style={{ display: 'flex', alignItems: 'center', gap: '7px', fontSize: '9px', fontWeight: '800' }}>
                <a href="/privacy.html" style={{ color: '#64748b', textDecoration: 'none' }}>개인정보처리방침</a>
                <span aria-hidden="true" style={{ color: '#cbd5e1' }}>·</span>
                <a href="/terms.html" style={{ color: '#64748b', textDecoration: 'none' }}>이용약관</a>
                <span aria-hidden="true" style={{ color: '#cbd5e1' }}>·</span>
                <a href="/support.html" style={{ color: '#64748b', textDecoration: 'none' }}>지원</a>
              </span>
            </div>
          </div>
        </div>

          {/* Footer */}
        {sidebarFooterVariant === 'full' && (
          <div className="sidebar-footer sidebar-footer-full" style={{ padding: '18px 32px', borderTop: '1px solid #f3f4f6', backgroundColor: '#f9fafb', display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '12px' }}>
            <div className="sidebar-footer-meta" style={{ display: 'flex', flexDirection: 'column', gap: '4px', minWidth: 0 }}>
              <span style={{ fontSize: "11px", fontWeight: "900", color: "#111827", letterSpacing: "0.05em" }}>{savedPlaceEntries.length} 저장 • {totalSpots} 일정</span>
              <span style={{ display: 'flex', alignItems: 'center', gap: '7px', fontSize: '9px', fontWeight: '800' }}>
                <a href="/privacy.html" style={{ color: '#64748b', textDecoration: 'none' }}>개인정보처리방침</a>
                <span aria-hidden="true" style={{ color: '#cbd5e1' }}>·</span>
                <a href="/terms.html" style={{ color: '#64748b', textDecoration: 'none' }}>이용약관</a>
                <span aria-hidden="true" style={{ color: '#cbd5e1' }}>·</span>
                <a href="/support.html" style={{ color: '#64748b', textDecoration: 'none' }}>지원</a>
              </span>
            </div>
            <span style={{ fontSize: "10px", fontWeight: "800", color: saveStatusColor }} role="status" aria-live="polite">{saveStatusLabel}</span>
            <button onClick={() => setSidebarOpen(false)} style={{ fontSize: '11px', fontWeight: '900', color: '#9ca3af', background: 'none', border: 'none', cursor: 'pointer', letterSpacing: '0.05em' }}>닫기</button>
          </div>
        )}
        </aside>

        {isBottomNavigationViewport && !isSoftKeyboardOpen && (
          <nav className="mobile-bottom-navigation" aria-label="주요 메뉴">
            {bottomNavigationItems.map((item) => {
              const isActive = mobileRootTab === item.key;
              const Icon = item.key === 'trips'
                ? Plane
                : item.key === 'favorites'
                ? Heart
                : item.key === 'budget'
                ? Wallet
                : item.key === 'memory'
                ? FileText
                : Menu;
              return (
                <button
                  key={`mobile-bottom-nav-${item.key}`}
                  type="button"
                  className={`mobile-bottom-navigation-item${isActive ? ' is-active' : ''}`}
                  data-tab-key={item.key}
                  onClick={() => handleBottomNavigationSelect(item.key)}
                  aria-current={isActive ? 'page' : undefined}
                >
                  <Icon size={19} strokeWidth={isActive ? 2.5 : 2} fill={item.key === 'favorites' && isActive ? 'currentColor' : 'none'} aria-hidden="true" />
                  <span>{item.label}</span>
                </button>
              );
            })}
          </nav>
        )}

        {syncConflictNotice && (
          <div className="sync-conflict-banner" role="status" aria-live="polite">
            <span className="sync-conflict-banner-icon" aria-hidden="true"><AlertCircle size={16} /></span>
            <span className="sync-conflict-banner-content">
              <strong>기기 간 변경사항 동기화</strong>
              <span>{syncConflictNotice.kind === 'revision'
                ? `다른 기기에서 먼저 수정한 자료 ${syncConflictNotice.conflicts}건이 있어요. 이 기기의 변경사항은 재시도 대기열에 보존했습니다.`
                : syncConflictNotice.kind === 'migration'
                  ? `기존 자료 ${syncConflictNotice.conflicts}건은 서로 달라 자동으로 덮지 않았습니다. 원본은 유지되어 있어요.`
                  : `여행 데이터 ${syncConflictNotice.conflicts}건을 최신 변경 기준으로 정리했습니다.`}</span>
            </span>
            {syncConflictNotice.kind === 'revision' && (
              <button type="button" onClick={() => setSyncInitAttempt(attempt => attempt + 1)}>충돌 해결</button>
            )}
            <button type="button" onClick={dismissSyncConflictNotice}>확인</button>
          </div>
        )}

        {syncMigration && (
          <SyncMigrationDialog
            summary={syncMigration}
            busy={isSyncMigrationBusy}
            onImportSafe={handleImportSafeSyncData}
            onUseDevice={handleUseDeviceSyncData}
            onUseCloud={handleUseCloudSyncData}
            onLater={handleDeferSyncMigration}
          />
        )}

      {/* Share Toast Notification */}
      {hasTriggeredToast && (
        <div style={{ 
          position: 'fixed', 
          bottom: '32px', 
          left: '50%', 
          transform: `translateX(-50%) translateY(${showShareToast ? '0' : '100px'})`, 
          opacity: showShareToast ? 1 : 0,
          visibility: showShareToast ? 'visible' : 'hidden',
          zIndex: 10000,
          transition: 'all 0.5s cubic-bezier(0.175, 0.885, 0.32, 1.275)',
          pointerEvents: showShareToast ? 'auto' : 'none'
        }}>
          <div style={{ 
            backgroundColor: 'rgba(17, 24, 39, 0.9)', 
            backdropFilter: 'blur(12px)', 
            color: 'white', 
            padding: '16px 24px', 
            borderRadius: '20px', 
            boxShadow: '0 20px 40px rgba(0,0,0,0.3)',
            display: 'flex',
            alignItems: 'center',
            gap: '16px',
            minWidth: '320px'
          }}>
            <div style={{ width: '40px', height: '40px', backgroundColor: '#8b5cf6', borderRadius: '12px', display: 'flex', alignItems: 'center', justifyContent: 'center', flexShrink: 0 }}>
              <Users size={20} color="white" />
            </div>
            <div>
              <h4 style={{ margin: '0 0 4px 0', fontSize: '14px', fontWeight: '900', color: '#a78bfa' }}>공유 링크 복사됨</h4>
              <p style={{ margin: 0, fontSize: '12px', fontWeight: '700', color: '#d1d5db', lineHeight: 1.4 }}>링크를 받은 사람은 일정을 보고 수정할 수 있습니다.<br/>내 여행에서 공유 해제를 누르면 링크를 폐기할 수 있어요.</p>
            </div>
            <button 
              aria-label="알림 닫기"
              title="알림 닫기"
              onClick={() => setShowShareToast(false)}
              style={{ marginLeft: 'auto', background: 'none', border: 'none', color: '#4b5563', cursor: 'pointer', padding: '4px' }}
            >
              <X size={18} />
            </button>
          </div>
        </div>
      )}

      {mergeNotice && (
        <div role="status" style={{ position: 'fixed', top: '20px', left: '50%', transform: 'translateX(-50%)', zIndex: 11000, width: 'min(92vw, 480px)', padding: '16px 18px', borderRadius: '18px', backgroundColor: '#ecfdf5', border: '1px solid #a7f3d0', boxShadow: '0 12px 30px rgba(15,23,42,0.12)', display: 'flex', alignItems: 'flex-start', gap: '10px' }}>
          <Check size={18} color="#059669" style={{ flexShrink: 0, marginTop: '1px' }} />
          <div style={{ flex: 1 }}>
            <strong style={{ display: 'block', color: '#065f46', fontSize: '13px', marginBottom: '4px' }}>기존 일정과 동기화했습니다</strong>
            <span style={{ color: '#047857', fontSize: '12px', lineHeight: 1.5 }}>로그인 전 저장된 여행 {mergeNotice.trips}개{mergeNotice.favorites > 0 ? `와 장소 ${mergeNotice.favorites}개` : ''}를 계정에 병합했습니다.</span>
          </div>
          <button type="button" aria-label="동기화 안내 닫기" onClick={() => setMergeNotice(null)} style={{ border: 'none', background: 'none', color: '#059669', cursor: 'pointer', padding: '2px' }}><X size={16} /></button>
        </div>
      )}

      {showAccountDeleteModal && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="account-delete-modal-title"
          onKeyDown={(event) => {
            if (event.key === 'Escape') closeAccountDeleteModal();
          }}
          style={{ position: 'fixed', inset: 0, zIndex: 14500, backgroundColor: 'rgba(15, 23, 42, 0.58)', backdropFilter: 'blur(8px)', display: 'flex', alignItems: 'center', justifyContent: 'center', padding: '20px' }}
        >
          <form
            onSubmit={handleDeleteAccount}
            style={{ width: '100%', maxWidth: '430px', maxHeight: 'calc(100vh - 40px)', overflowY: 'auto', position: 'relative', padding: '28px 24px', borderRadius: '26px', backgroundColor: 'white', boxShadow: '0 25px 60px rgba(15, 23, 42, 0.3)' }}
          >
            <button
              type="button"
              aria-label="계정 삭제 창 닫기"
              onClick={closeAccountDeleteModal}
              disabled={isDeletingAccount}
              style={{ position: 'absolute', top: '18px', right: '18px', width: '34px', height: '34px', display: 'flex', alignItems: 'center', justifyContent: 'center', border: 'none', borderRadius: '50%', backgroundColor: '#f1f5f9', color: '#64748b', cursor: isDeletingAccount ? 'not-allowed' : 'pointer' }}
            >
              <X size={18} />
            </button>
            <div style={{ width: '46px', height: '46px', display: 'flex', alignItems: 'center', justifyContent: 'center', marginBottom: '14px', borderRadius: '15px', backgroundColor: '#fff1f2', color: '#e11d48' }}>
              <Trash2 size={22} />
            </div>
            <h2 id="account-delete-modal-title" style={{ margin: 0, color: '#0f172a', fontSize: '22px', fontWeight: '900', letterSpacing: '-0.04em' }}>계정을 영구 삭제할까요?</h2>
            <p style={{ margin: '10px 0 0', color: '#475569', fontSize: '12px', fontWeight: '700', lineHeight: 1.65 }}>
              <strong>{session?.user?.email || '현재 로그인 계정'}</strong>의 인증 계정, 클라우드에 동기화된 여행 데이터와 이 계정에서 만든 공유 일정과 공동 여행이 삭제됩니다. 이 기기에 저장한 해당 계정의 사진, 예약 파일과 미전송 변경도 삭제됩니다.
            </p>
            <div style={{ margin: '16px 0', padding: '13px 14px', borderRadius: '14px', backgroundColor: '#fff7ed', color: '#9a3412', fontSize: '11px', fontWeight: '800', lineHeight: 1.55 }}>
              내가 만든 공동 여행에서 동행자가 서버에 저장한 개인 메모와 개인 지출은 각자의 ‘내 기록’ 여행으로 옮겨집니다. 아직 전송되지 않은 수정은 보관되지 않습니다. 삭제된 자료는 복구할 수 없으며 이 기기의 비로그인 여행은 유지됩니다.
            </div>
            <label htmlFor="account-delete-confirmation" style={{ display: 'flex', flexDirection: 'column', gap: '7px', color: '#475569', fontSize: '11px', fontWeight: '900' }}>
              계속하려면 아래에 <strong style={{ color: '#be123c' }}>삭제</strong>를 입력하세요.
              <input
                id="account-delete-confirmation"
                autoFocus
                type="text"
                autoComplete="off"
                value={accountDeleteConfirmation}
                onChange={(event) => { setAccountDeleteConfirmation(event.target.value); setAccountDeleteError(''); }}
                disabled={isDeletingAccount}
                placeholder="삭제"
                style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: `1px solid ${accountDeleteError ? '#fca5a5' : '#e2e8f0'}`, borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '800', outline: 'none' }}
              />
            </label>
            {accountDeleteError && <p role="alert" style={{ margin: '10px 0 0', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#fef2f2', color: '#dc2626', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{accountDeleteError}</p>}
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1.25fr', gap: '9px', marginTop: '20px' }}>
              <button type="button" onClick={closeAccountDeleteModal} disabled={isDeletingAccount} style={{ padding: '13px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: 'white', color: '#475569', fontSize: '12px', fontWeight: '900', cursor: isDeletingAccount ? 'not-allowed' : 'pointer' }}>취소</button>
              <button type="submit" disabled={accountDeleteConfirmation !== '삭제' || isDeletingAccount} style={{ padding: '13px', border: 'none', borderRadius: '13px', backgroundColor: '#e11d48', color: 'white', fontSize: '12px', fontWeight: '900', cursor: accountDeleteConfirmation !== '삭제' || isDeletingAccount ? 'not-allowed' : 'pointer', opacity: accountDeleteConfirmation !== '삭제' || isDeletingAccount ? 0.5 : 1 }}>
                {isDeletingAccount ? '삭제 중…' : '계정 영구 삭제'}
              </button>
            </div>
          </form>
        </div>
      )}

      {showAuthModal && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="auth-modal-title"
          onKeyDown={(event) => {
            if (event.key === 'Escape') closeAuthModal();
          }}
          style={{ position: 'fixed', inset: 0, zIndex: 14000, backgroundColor: 'rgba(15, 23, 42, 0.48)', backdropFilter: 'blur(8px)', display: 'flex', alignItems: 'center', justifyContent: 'center', padding: '20px', animation: 'fadeIn 0.2s ease-out' }}
        >
          <form
            onSubmit={handleEmailAuthSubmit}
            style={{ width: '100%', maxWidth: '420px', maxHeight: 'calc(100vh - 40px)', overflowY: 'auto', position: 'relative', padding: '28px 24px', borderRadius: '28px', backgroundColor: 'white', boxShadow: '0 25px 60px rgba(15, 23, 42, 0.25)', animation: 'slideUp 0.3s cubic-bezier(0.16, 1, 0.3, 1)' }}
          >
            <button
              type="button"
              aria-label="로그인 창 닫기"
              title="닫기"
              onClick={closeAuthModal}
              disabled={authSubmitting}
              style={{ position: 'absolute', top: '20px', right: '20px', width: '34px', height: '34px', display: 'flex', alignItems: 'center', justifyContent: 'center', border: 'none', borderRadius: '50%', backgroundColor: '#f1f5f9', color: '#64748b', cursor: authSubmitting ? 'not-allowed' : 'pointer', opacity: authSubmitting ? 0.5 : 1 }}
            >
              <X size={18} />
            </button>

            <div style={{ paddingRight: '44px', marginBottom: '22px' }}>
              <div style={{ width: '42px', height: '42px', display: 'flex', alignItems: 'center', justifyContent: 'center', marginBottom: '12px', borderRadius: '14px', backgroundColor: '#eff6ff', color: '#2563eb' }}>
                {authMode === 'reset' ? <Mail size={21} /> : <Lock size={21} />}
              </div>
              <h2 id="auth-modal-title" style={{ margin: 0, color: '#0f172a', fontSize: '22px', fontWeight: '900', letterSpacing: '-0.04em' }}>
                {authMode === 'signup' ? '회원가입' : authMode === 'reset' ? '비밀번호 찾기' : authMode === 'new-password' ? '새 비밀번호 설정' : '로그인'}
              </h2>
              <p style={{ margin: '7px 0 0', color: '#64748b', fontSize: '12px', lineHeight: 1.5 }}>
                {authMode === 'signup' ? '이메일로 계정을 만들고 여행 데이터를 안전하게 동기화하세요.' : authMode === 'reset' ? '가입한 이메일을 입력하면 비밀번호 재설정 링크를 보내드립니다.' : authMode === 'new-password' ? '새 비밀번호를 입력하면 계정 복구가 완료됩니다.' : `Google 또는 이메일로 ${BRAND_NAME_KO}를 이용하세요.`}
              </p>
            </div>

            {authMode !== 'new-password' && (
              <>
                <button
                  type="button"
                  onClick={handleGoogleLogin}
                  disabled={authSubmitting}
                  style={{ width: '100%', display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px', padding: '13px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: 'white', color: '#334155', fontSize: '13px', fontWeight: '900', cursor: authSubmitting ? 'not-allowed' : 'pointer', opacity: authSubmitting ? 0.6 : 1 }}
                >
                  <img src="https://www.google.com/favicon.ico" width="16" height="16" alt="Google" /> Google로 계속하기
                </button>
                <div style={{ display: 'flex', alignItems: 'center', gap: '10px', margin: '18px 0', color: '#94a3b8', fontSize: '10px', fontWeight: '800' }}>
                  <span style={{ flex: 1, height: '1px', backgroundColor: '#e2e8f0' }} /> 또는 이메일 사용 <span style={{ flex: 1, height: '1px', backgroundColor: '#e2e8f0' }} />
                </div>
              </>
            )}

            {authMode !== 'new-password' && (
              <label htmlFor="auth-email" style={{ display: 'flex', flexDirection: 'column', gap: '7px', marginBottom: '14px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>이메일</span>
                <div style={{ position: 'relative' }}>
                  <Mail size={16} color="#94a3b8" style={{ position: 'absolute', left: '13px', top: '14px' }} />
                  <input id="auth-email" autoFocus type="email" value={authEmail} onChange={(event) => { setAuthEmail(event.target.value); setAuthError(''); }} placeholder="you@example.com" autoComplete="email" disabled={authSubmitting} style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px 13px 38px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }} />
                </div>
              </label>
            )}

            {authMode !== 'reset' && (
              <label htmlFor="auth-password" style={{ display: 'flex', flexDirection: 'column', gap: '7px', marginBottom: '14px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>비밀번호</span>
                <div style={{ position: 'relative' }}>
                  <Lock size={16} color="#94a3b8" style={{ position: 'absolute', left: '13px', top: '14px' }} />
                  <input id="auth-password" type={showAuthPassword ? 'text' : 'password'} value={authPassword} onChange={(event) => { setAuthPassword(event.target.value); setAuthError(''); }} placeholder="6자 이상" autoComplete={authMode === 'signup' ? 'new-password' : 'current-password'} disabled={authSubmitting} style={{ width: '100%', boxSizing: 'border-box', padding: '13px 42px 13px 38px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }} />
                  <button type="button" aria-label={showAuthPassword ? '비밀번호 숨기기' : '비밀번호 보기'} onClick={() => setShowAuthPassword((visible) => !visible)} style={{ position: 'absolute', right: '8px', top: '7px', width: '30px', height: '30px', display: 'flex', alignItems: 'center', justifyContent: 'center', border: 'none', borderRadius: '8px', background: 'transparent', color: '#94a3b8', cursor: 'pointer' }}>{showAuthPassword ? <EyeOff size={16} /> : <Eye size={16} />}</button>
                </div>
              </label>
            )}

            {(authMode === 'signup' || authMode === 'new-password') && (
              <label htmlFor="auth-password-confirm" style={{ display: 'flex', flexDirection: 'column', gap: '7px', marginBottom: '14px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>비밀번호 확인</span>
                <input id="auth-password-confirm" type={showAuthPassword ? 'text' : 'password'} value={authPasswordConfirm} onChange={(event) => { setAuthPasswordConfirm(event.target.value); setAuthError(''); }} placeholder="비밀번호를 한 번 더 입력해주세요" autoComplete="new-password" disabled={authSubmitting} style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }} />
              </label>
            )}

            {authError && <p role="alert" style={{ margin: '2px 0 12px', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#fef2f2', color: '#dc2626', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{authError}</p>}
            {authMessage && <p role="status" style={{ margin: '2px 0 12px', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#eff6ff', color: '#1d4ed8', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{authMessage}</p>}

            <button type="submit" disabled={authSubmitting} style={{ width: '100%', padding: '14px', border: 'none', borderRadius: '14px', backgroundColor: '#2563eb', color: 'white', fontSize: '14px', fontWeight: '900', cursor: authSubmitting ? 'wait' : 'pointer', opacity: authSubmitting ? 0.7 : 1, boxShadow: '0 10px 20px rgba(37, 99, 235, 0.2)' }}>
              {authSubmitting ? '처리 중...' : authMode === 'signup' ? '이메일로 회원가입' : authMode === 'reset' ? '재설정 메일 보내기' : authMode === 'new-password' ? '비밀번호 저장' : '이메일로 로그인'}
            </button>

            {authMode === 'login' && (
              <div style={{ display: 'flex', justifyContent: 'space-between', gap: '10px', marginTop: '16px' }}>
                <button type="button" onClick={() => openAuthModal('signup')} style={{ padding: 0, border: 'none', background: 'none', color: '#2563eb', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>회원가입</button>
                <button type="button" onClick={() => openAuthModal('reset')} style={{ padding: 0, border: 'none', background: 'none', color: '#64748b', fontSize: '11px', fontWeight: '800', cursor: 'pointer' }}>비밀번호 찾기</button>
              </div>
            )}
            {authMode === 'signup' && <button type="button" onClick={() => openAuthModal('login')} style={{ width: '100%', marginTop: '16px', padding: 0, border: 'none', background: 'none', color: '#2563eb', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>이미 계정이 있나요? 로그인</button>}
            {authMode === 'reset' && <button type="button" onClick={() => openAuthModal('login')} style={{ width: '100%', marginTop: '16px', padding: 0, border: 'none', background: 'none', color: '#2563eb', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}>로그인으로 돌아가기</button>}
            <div style={{ display: 'flex', justifyContent: 'center', alignItems: 'center', gap: '8px', marginTop: '20px', color: '#94a3b8', fontSize: '10px', fontWeight: '800' }}>
              <a href="/privacy.html" style={{ color: 'inherit', textDecoration: 'none' }}>개인정보처리방침</a>
              <span aria-hidden="true">·</span>
              <a href="/terms.html" style={{ color: 'inherit', textDecoration: 'none' }}>이용약관</a>
              <span aria-hidden="true">·</span>
              <a href="/support.html" style={{ color: 'inherit', textDecoration: 'none' }}>지원</a>
            </div>
          </form>
        </div>
      )}

      {showCreateTripModal && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="create-trip-modal-title"
          onKeyDown={(event) => {
            if (event.key === 'Escape') cancelCreateTrip();
          }}
          style={{
            position: 'fixed', inset: 0, zIndex: 13000,
            backgroundColor: 'rgba(15, 23, 42, 0.45)', backdropFilter: 'blur(8px)',
            display: 'flex', alignItems: 'center', justifyContent: 'center',
            padding: '20px', animation: 'fadeIn 0.2s ease-out'
          }}
        >
          <form
            onSubmit={(event) => { event.preventDefault(); saveNewTrip(); }}
            style={{
              backgroundColor: 'white', borderRadius: '28px', width: '100%', maxWidth: '440px',
              maxHeight: 'calc(100vh - 40px)', overflowY: 'auto', padding: '28px 24px',
              boxShadow: '0 25px 60px rgba(15, 23, 42, 0.25)', position: 'relative',
              animation: 'slideUp 0.3s cubic-bezier(0.16, 1, 0.3, 1)'
            }}
          >
            <button
              type="button"
              aria-label="새 여행 만들기 창 닫기"
              title="닫기"
              onClick={cancelCreateTrip}
              style={{ position: 'absolute', top: '20px', right: '20px', border: 'none', background: '#f1f5f9', width: '34px', height: '34px', borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#64748b', cursor: 'pointer' }}
            >
              <X size={18} />
            </button>

            <div style={{ paddingRight: '44px', marginBottom: '24px' }}>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', padding: '6px 9px', borderRadius: '999px', backgroundColor: '#f5f3ff', color: '#7c3aed', fontSize: '11px', fontWeight: '900', marginBottom: '10px' }}>
                <PlusCircle size={14} /> 새 여행
              </div>
              <h2 id="create-trip-modal-title" style={{ margin: 0, color: '#0f172a', fontSize: '22px', fontWeight: '900', letterSpacing: '-0.04em' }}>여행 기본 정보</h2>
              <p style={{ margin: '7px 0 0', color: '#64748b', fontSize: '12px', lineHeight: 1.5 }}>일정을 추가하기 전에 여행 이름과 기간을 입력해주세요.</p>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '15px' }}>
              <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>여행 이름 <span style={{ color: '#ef4444' }}>*</span></span>
                <input
                  autoFocus
                  type="text"
                  aria-label="여행 이름"
                  value={createTripData.name}
                  onChange={(event) => { setCreateTripData({ ...createTripData, name: event.target.value }); setCreateTripError(''); }}
                  placeholder="예: 나트랑 4박 5일 여행"
                  maxLength={80}
                  style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }}
                />
              </label>

              <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>여행 국가 <span style={{ color: '#94a3b8', fontWeight: '700' }}>(선택)</span></span>
                <select
                  value={createTripData.country}
                  onChange={(event) => setCreateTripData({ ...createTripData, country: event.target.value })}
                  style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }}
                >
                  <option value="">나라를 선택해주세요</option>
                  {COUNTRY_OPTIONS.map((countryName) => (
                    <option key={`create-trip-country-${countryName}`} value={countryName}>{countryName}</option>
                  ))}
                </select>
              </label>

              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '10px' }}>
                <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                  <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>시작일 <span style={{ color: '#ef4444' }}>*</span></span>
                  <input
                    type="date"
                    value={createTripData.startDate}
                    onChange={(event) => setCreateTripData({ ...createTripData, startDate: event.target.value })}
                    style={{ width: '100%', boxSizing: 'border-box', padding: '13px 10px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '13px', fontWeight: '700', outline: 'none' }}
                  />
                </label>
                <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                  <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>종료일 <span style={{ color: '#ef4444' }}>*</span></span>
                  <input
                    type="date"
                    value={createTripData.endDate}
                    onChange={(event) => setCreateTripData({ ...createTripData, endDate: event.target.value })}
                    style={{ width: '100%', boxSizing: 'border-box', padding: '13px 10px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '13px', fontWeight: '700', outline: 'none' }}
                  />
                </label>
              </div>

              <div className="trip-editor-currency">
                <span><Wallet size={14} aria-hidden="true" /> 기본 통화</span>
                <strong>{countryToCurrency[createTripData.country] || 'USD'}</strong>
              </div>

              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '12px', padding: '12px 14px', borderRadius: '13px', backgroundColor: createTripDayCount > 0 ? '#eff6ff' : '#f8fafc', color: createTripDayCount > 0 ? '#2563eb' : '#94a3b8', fontSize: '12px', fontWeight: '800' }}>
                <span>생성될 일정</span>
                <strong>{createTripDayCount > 0 ? `${createTripDayCount}일차` : '날짜를 확인해주세요'}</strong>
              </div>
            </div>

            {createTripError && (
              <p role="alert" style={{ margin: '14px 0 0', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#fef2f2', color: '#dc2626', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{createTripError}</p>
            )}

            <div style={{ display: 'flex', gap: '10px', marginTop: '24px' }}>
              <button
                type="button"
                onClick={cancelCreateTrip}
                style={{ flex: 1, padding: '14px', border: '1px solid #e2e8f0', borderRadius: '14px', backgroundColor: 'white', color: '#64748b', fontSize: '14px', fontWeight: '900', cursor: 'pointer' }}
              >
                취소
              </button>
              <button
                type="submit"
                style={{ flex: 1.6, padding: '14px', border: 'none', borderRadius: '14px', backgroundColor: '#8b5cf6', color: 'white', fontSize: '14px', fontWeight: '900', cursor: 'pointer', boxShadow: '0 10px 20px rgba(139, 92, 246, 0.22)' }}
              >
                여행 만들기
              </button>
            </div>
          </form>
        </div>
      )}

      {showEditTripModal && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="edit-trip-modal-title"
          onKeyDown={(event) => {
            if (event.key === 'Escape') cancelEditTrip();
          }}
          style={{
            position: 'fixed', inset: 0, zIndex: 13000,
            backgroundColor: 'rgba(15, 23, 42, 0.45)', backdropFilter: 'blur(8px)',
            display: 'flex', alignItems: 'center', justifyContent: 'center',
            padding: '20px', animation: 'fadeIn 0.2s ease-out'
          }}
        >
          <form
            onSubmit={(event) => { event.preventDefault(); saveRenameTrip(editingTripId); }}
            style={{
              backgroundColor: 'white', borderRadius: '28px', width: '100%', maxWidth: '440px',
              maxHeight: 'calc(100vh - 40px)', overflowY: 'auto', padding: '28px 24px',
              boxShadow: '0 25px 60px rgba(15, 23, 42, 0.25)', position: 'relative',
              animation: 'slideUp 0.3s cubic-bezier(0.16, 1, 0.3, 1)'
            }}
          >
            <button
              type="button"
              aria-label="여행 정보 수정 창 닫기"
              title="닫기"
              onClick={cancelEditTrip}
              style={{ position: 'absolute', top: '20px', right: '20px', border: 'none', background: '#f1f5f9', width: '34px', height: '34px', borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#64748b', cursor: 'pointer' }}
            >
              <X size={18} />
            </button>

            <div style={{ paddingRight: '44px', marginBottom: '24px' }}>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', padding: '6px 9px', borderRadius: '999px', backgroundColor: '#eff6ff', color: '#2563eb', fontSize: '11px', fontWeight: '900', marginBottom: '10px' }}>
                <Edit2 size={14} /> 여행 정보 수정
              </div>
              <h2 id="edit-trip-modal-title" style={{ margin: 0, color: '#0f172a', fontSize: '22px', fontWeight: '900', letterSpacing: '-0.04em' }}>여행 기본 정보</h2>
              <p style={{ margin: '7px 0 0', color: '#64748b', fontSize: '12px', lineHeight: 1.5 }}>여행 이름, 국가와 기간을 한 곳에서 수정할 수 있습니다.</p>
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '15px' }}>
              <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>여행 이름 <span style={{ color: '#ef4444' }}>*</span></span>
                <input
                  autoFocus
                  type="text"
                  value={editTripData.name}
                  onChange={(event) => { setEditTripData({ ...editTripData, name: event.target.value }); setEditTripError(''); }}
                  placeholder="예: 나트랑 4박 5일 여행"
                  maxLength={80}
                  style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }}
                />
              </label>

              <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>여행 국가 <span style={{ color: '#94a3b8', fontWeight: '700' }}>(선택)</span></span>
                <select
                  value={editTripData.country}
                  onChange={(event) => { setEditTripData({ ...editTripData, country: event.target.value }); setEditTripError(''); }}
                  style={{ width: '100%', boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }}
                >
                  <option value="">나라를 선택해주세요</option>
                  {COUNTRY_OPTIONS.map((countryName) => (
                    <option key={`edit-trip-country-${countryName}`} value={countryName}>{countryName}</option>
                  ))}
                </select>
              </label>

              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '10px' }}>
                <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                  <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>시작일 <span style={{ color: '#ef4444' }}>*</span></span>
                  <input
                    type="date"
                    value={editTripData.startDate}
                    onChange={(event) => { setEditTripData({ ...editTripData, startDate: event.target.value }); setEditTripError(''); }}
                    style={{ width: '100%', boxSizing: 'border-box', padding: '13px 10px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '13px', fontWeight: '700', outline: 'none' }}
                  />
                </label>
                <label style={{ display: 'flex', flexDirection: 'column', gap: '7px' }}>
                  <span style={{ color: '#475569', fontSize: '11px', fontWeight: '900' }}>종료일 <span style={{ color: '#ef4444' }}>*</span></span>
                  <input
                    type="date"
                    value={editTripData.endDate}
                    onChange={(event) => { setEditTripData({ ...editTripData, endDate: event.target.value }); setEditTripError(''); }}
                    style={{ width: '100%', boxSizing: 'border-box', padding: '13px 10px', border: '1px solid #e2e8f0', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '13px', fontWeight: '700', outline: 'none' }}
                  />
                </label>
              </div>

              <div className="trip-editor-currency">
                <span><Wallet size={14} aria-hidden="true" /> 기본 통화</span>
                <strong>{(editTripData.country && editTripData.country !== editedTrip?.country
                    ? countryToCurrency[editTripData.country] : editedTrip?.budgetSettings?.travelCurrency)
                    || countryToCurrency[editTripData.country] || 'USD'}</strong>
              </div>

              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '12px', padding: '12px 14px', borderRadius: '13px', backgroundColor: editTripDayCount > 0 ? '#eff6ff' : '#f8fafc', color: editTripDayCount > 0 ? '#2563eb' : '#94a3b8', fontSize: '12px', fontWeight: '800' }}>
                <span>변경될 일정</span>
                <strong>{editTripDayCount > 0 ? `${editTripDayCount}일차` : '날짜를 확인해주세요'}</strong>
              </div>
            </div>

            {editTripError && (
              <p role="alert" style={{ margin: '14px 0 0', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#fef2f2', color: '#dc2626', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{editTripError}</p>
            )}

            <div style={{ display: 'flex', gap: '10px', marginTop: '24px' }}>
              <button
                type="button"
                onClick={cancelEditTrip}
                style={{ flex: 1, padding: '14px', border: '1px solid #e2e8f0', borderRadius: '14px', backgroundColor: 'white', color: '#64748b', fontSize: '14px', fontWeight: '900', cursor: 'pointer' }}
              >
                취소
              </button>
              <button
                type="submit"
                style={{ flex: 1.6, padding: '14px', border: 'none', borderRadius: '14px', backgroundColor: '#2563eb', color: 'white', fontSize: '14px', fontWeight: '900', cursor: 'pointer', boxShadow: '0 10px 20px rgba(37, 99, 235, 0.22)' }}
              >
                저장
              </button>
            </div>
          </form>
        </div>
      )}

      {promptTrip && (
        <LinkShareDialog trip={promptTrip} revoking={Boolean(sharePrompt.revokeId)}
          onCancel={() => setSharePrompt(null)}
          onConfirm={async () => {
            if (sharePrompt.revokeId) await stopSharingTrip(promptTrip.id, sharePrompt.revokeId);
            else await shareTrip(promptTrip.id, { legacy: true, confirmed: true });
            setSharePrompt(null);
          }} />
      )}
      {teamSource && teamSource.actor === session?.user?.id && (
        <Suspense fallback={<p role="status">공동 여행을 불러오고 있어요.</p>}>
          <TeamBoard key={teamSource.actor} actor={teamSource.actor} rpc={teamRequest}
            source={teamSource.trip} onClose={() => setTeamSource(null)}
            onLegacyCreate={() => {
              setTeamSource(null);
              void shareTrip(teamSource.trip.id, { legacy: true });
            }}
            onLegacy={() => { setTeamSource(null); openJoinTripModal(); }} />
        </Suspense>
      )}
      {showJoinTripModal && (
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="join-trip-modal-title"
          onKeyDown={(event) => {
            if (event.key === 'Escape') cancelJoinTrip();
          }}
          style={{
            position: 'fixed', inset: 0, zIndex: 13000,
            backgroundColor: 'rgba(15, 23, 42, 0.45)', backdropFilter: 'blur(8px)',
            display: 'flex', alignItems: 'center', justifyContent: 'center',
            padding: '20px', animation: 'fadeIn 0.2s ease-out'
          }}
        >
          <form
            onSubmit={(event) => { event.preventDefault(); joinSharedTrip(); }}
            style={{
              backgroundColor: 'white', borderRadius: '28px', width: '100%', maxWidth: '420px',
              padding: '28px 24px', boxShadow: '0 25px 60px rgba(15, 23, 42, 0.25)',
              position: 'relative', animation: 'slideUp 0.3s cubic-bezier(0.16, 1, 0.3, 1)'
            }}
          >
            <button
              type="button"
              aria-label="참여하기 창 닫기"
              title="닫기"
              onClick={cancelJoinTrip}
              disabled={isJoiningTrip}
              style={{ position: 'absolute', top: '20px', right: '20px', border: 'none', background: '#f1f5f9', width: '34px', height: '34px', borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#64748b', cursor: isJoiningTrip ? 'not-allowed' : 'pointer', opacity: isJoiningTrip ? 0.5 : 1 }}
            >
              <X size={18} />
            </button>

            <div style={{ paddingRight: '44px', marginBottom: '22px' }}>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', padding: '6px 9px', borderRadius: '999px', backgroundColor: '#ecfdf5', color: '#059669', fontSize: '11px', fontWeight: '900', marginBottom: '10px' }}>
                <Users size={14} /> 공유 일정
              </div>
              <h2 id="join-trip-modal-title" style={{ margin: 0, color: '#0f172a', fontSize: '22px', fontWeight: '900', letterSpacing: '-0.04em' }}>여행에 참여하기</h2>
              <p style={{ margin: '7px 0 0', color: '#64748b', fontSize: '12px', lineHeight: 1.5 }}>친구에게 받은 공유 코드를 입력하면 여행 일정이 내 목록에 추가됩니다.</p>
            </div>

            <label htmlFor="join-trip-code" style={{ display: 'block', color: '#475569', fontSize: '11px', fontWeight: '900', marginBottom: '8px' }}>공유 코드</label>
            <div style={{ display: 'flex', gap: '8px', alignItems: 'stretch' }}>
              <input
                id="join-trip-code"
                autoFocus
                type="text"
                value={joinTripCode}
                onChange={(event) => { setJoinTripCode(event.target.value); setJoinTripError(''); }}
                placeholder="공유 코드를 붙여넣어 주세요"
                autoComplete="off"
                spellCheck="false"
                disabled={isJoiningTrip}
                style={{ flex: 1, minWidth: 0, boxSizing: 'border-box', padding: '13px 14px', border: '1px solid #d1fae5', borderRadius: '13px', backgroundColor: '#f8fafc', color: '#0f172a', fontSize: '14px', fontWeight: '700', outline: 'none' }}
              />
              <button
                type="button"
                onClick={pasteJoinTripCode}
                disabled={isJoiningTrip}
                aria-label="클립보드에서 공유 코드 붙여넣기"
                title="클립보드에서 붙여넣기"
                style={{ flexShrink: 0, width: '48px', border: '1px solid #d1fae5', borderRadius: '13px', backgroundColor: '#ecfdf5', color: '#059669', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: isJoiningTrip ? 'not-allowed' : 'pointer', opacity: isJoiningTrip ? 0.5 : 1 }}
              >
                <Clipboard size={18} />
              </button>
            </div>

            {joinTripError && (
              <p role="alert" style={{ margin: '12px 0 0', padding: '10px 12px', borderRadius: '11px', backgroundColor: '#fef2f2', color: '#dc2626', fontSize: '12px', fontWeight: '800', lineHeight: 1.45 }}>{joinTripError}</p>
            )}

            <div style={{ display: 'flex', gap: '10px', marginTop: '24px' }}>
              <button
                type="button"
                onClick={cancelJoinTrip}
                disabled={isJoiningTrip}
                style={{ flex: 1, padding: '14px', border: '1px solid #e2e8f0', borderRadius: '14px', backgroundColor: 'white', color: '#64748b', fontSize: '14px', fontWeight: '900', cursor: isJoiningTrip ? 'not-allowed' : 'pointer', opacity: isJoiningTrip ? 0.5 : 1 }}
              >
                취소
              </button>
              <button
                type="submit"
                disabled={isJoiningTrip}
                style={{ flex: 1.6, padding: '14px', border: 'none', borderRadius: '14px', backgroundColor: '#059669', color: 'white', fontSize: '14px', fontWeight: '900', cursor: isJoiningTrip ? 'wait' : 'pointer', boxShadow: '0 10px 20px rgba(5, 150, 105, 0.2)', opacity: isJoiningTrip ? 0.7 : 1 }}
              >
                {isJoiningTrip ? '참여 중...' : '일정에 참여하기'}
              </button>
            </div>
          </form>
        </div>
      )}

      {showOnboarding && (
        <div style={{ position: 'fixed', inset: 0, zIndex: 12000, backgroundColor: 'rgba(15, 23, 42, 0.45)', backdropFilter: 'blur(6px)', display: 'flex', alignItems: 'center', justifyContent: 'center', padding: '20px' }}>
          <div style={{ width: '100%', maxWidth: '420px', backgroundColor: 'white', borderRadius: '28px', padding: '28px', boxShadow: '0 24px 80px rgba(15,23,42,0.25)' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '8px' }}>
              <div style={{ width: '42px', height: '42px', borderRadius: '14px', backgroundColor: '#eff6ff', color: '#2563eb', display: 'flex', alignItems: 'center', justifyContent: 'center' }}><Plane size={22} /></div>
              <div>
                <h2 style={{ margin: 0, fontSize: '20px', fontWeight: '900', color: '#0f172a' }}>여행을 시작해볼까요?</h2>
                <p style={{ margin: '4px 0 0', fontSize: '12px', color: '#64748b', fontWeight: '700' }}>3단계로 간단하게 일정을 만들 수 있어요.</p>
              </div>
            </div>
            <div style={{ display: 'flex', flexDirection: 'column', gap: '10px', margin: '24px 0' }}>
              {[['여행 만들기', '여행 이름과 날짜를 정해요.'], ['장소 검색', '지도에서 장소나 주소를 검색해요.'], ['일정 추가', '시간과 표시 이름을 정해 일정에 넣어요.']].map(([title, description], index) => (
                <div key={title} style={{ display: 'flex', alignItems: 'center', gap: '12px', padding: '12px', borderRadius: '14px', backgroundColor: onboardingStep === index ? '#eff6ff' : '#f8fafc', border: onboardingStep === index ? '1px solid #bfdbfe' : '1px solid transparent' }}>
                  <div style={{ width: '30px', height: '30px', flexShrink: 0, borderRadius: '50%', backgroundColor: onboardingStep >= index ? '#2563eb' : '#e2e8f0', color: onboardingStep >= index ? 'white' : '#64748b', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '13px', fontWeight: '900' }}>{index + 1}</div>
                  <div><strong style={{ display: 'block', fontSize: '13px', color: '#1e293b' }}>{title}</strong><span style={{ fontSize: '11px', color: '#64748b' }}>{description}</span></div>
                </div>
              ))}
            </div>
            <div style={{ display: 'flex', gap: '10px' }}>
              <button type="button" onClick={dismissOnboarding} style={{ flex: 1, padding: '13px', border: 'none', borderRadius: '14px', backgroundColor: '#f1f5f9', color: '#64748b', fontSize: '13px', fontWeight: '800', cursor: 'pointer' }}>나중에</button>
              <button type="button" onClick={handleOnboardingAction} style={{ flex: 1.5, padding: '13px', border: 'none', borderRadius: '14px', backgroundColor: '#2563eb', color: 'white', fontSize: '13px', fontWeight: '900', cursor: 'pointer' }}>{onboardingStep === 0 ? '여행 만들기' : onboardingStep === 1 ? '장소 검색하기' : '일정 추가하기'}</button>
            </div>
          </div>
        </div>
      )}

      {/* MAP VIEWPORT */}
      <div
        className={`map-wrapper ${isDragging ? 'is-dragging' : ''}`}
        style={{
          height: isSplitView
            ? '100%'
            : windowSize.width < 768 && sheetMode !== 'collapsed'
            ? `${mobileSheetPosition}px`
            : windowSize.width < 768 ? '100%' : undefined
        }}
      >
        {shouldRenderMapPane({
          isBottomNavigationViewport,
          mapVisible: mobileRootPresentation.mapVisible
        }) && (
          <MapPaneErrorBoundary onRetry={() => window.location.reload()}>
            <Suspense fallback={<div className="map-pane-loading-state" role="status" aria-label="지도 화면 불러오는 중"><div className="map-unavailable-spinner" aria-hidden="true" /></div>}>
              <LazyMapPane
                mapData={{ savedPlaceEntries, userLocation, activeDay, itinerary, reserveItems, searchResult, dayColors, getPoint, routeGroups: mapRouteGroups }}
                mapView={{ showFullRoute, showAllItineraryMarkers: viewMode === 'itinerary' && !activeDay, pinPlacementEnabled: viewMode === 'itinerary' && pinPlacementEnabled, routeSettings: mapRouteSettings, roadRoutes: mapRoadRoutes, selectedPlace, useFloatingPlacePanel, windowWidth: windowSize.width, sidebarOpen, activeTripId, tripName: activeTrip?.name, isReadOnlyTrip, itineraryDisplayName, itineraryEmoji, itineraryTime }}
                actions={{
                  onSaveMapImage: saveBlobAsFile,
                  onMapLoad: (loadedMap) => {
                    flushPendingMapCameraAction(loadedMap, mapRef, pendingMapCameraActionRef);
                    setMap(loadedMap);
                  },
                  onMapUnmount: () => { mapRef.current = null; setMap(null); },
                  onMapClick,
                  onTogglePinPlacement: viewMode === 'itinerary' && activeTrip && !isReadOnlyTrip
                    ? () => { setSelectedPlace(null); setPinPlacementEnabled(enabled => !enabled); }
                    : undefined,
                  onSelectedPlaceChange: setSelectedPlace,
                  onEditItineraryPlace: viewMode === 'itinerary' && !isReadOnlyTrip
                    ? (day, item) => { setSelectedPlace(null); startEditingItineraryItem(day, item); }
                    : undefined,
                  onMyLocation: handleMyLocation,
                  onOpenSidebar: () => setSidebarOpen(true),
                  onToggleFavorite: toggleFavorite,
                  selectedPlaceIsFavorite: Boolean(selectedFavorite),
                  onActiveDayChange: setActiveDay,
                  onItineraryDisplayNameChange: setItineraryDisplayName,
                  onItineraryEmojiChange: setItineraryEmoji,
                  onItineraryTimeChange: setItineraryTime,
                  onAddToItinerary: (place) => {
                    if (!activeDay) {
                      setModalConfig({ type: 'error', title: '추가 위치 미선택', message: '일차 또는 예비 목록을 먼저 선택해주세요.' });
                      setShowCustomModal(true);
                      return;
                    }
                    addToItinerary(place);
                  }
                }}
                formComponents={{ ItineraryEmojiPicker, PremiumTimeInput }}
              />
            </Suspense>
          </MapPaneErrorBoundary>
        )}
      </div>

      {selectedPlace && (
        <div className="mobile-place-add-overlay" role="dialog" aria-modal="true" aria-label={canAddSelectedPlaceToItinerary ? '장소를 일정에 추가' : '장소 정보 및 여행 안내'}>
          <div
            className={`mobile-place-add-panel${canAddSelectedPlaceToItinerary ? ' is-editable' : ' is-guidance'}`}
            onPointerDown={(event) => event.stopPropagation()}
            onTouchMove={(event) => event.stopPropagation()}
          >
            <div className="mobile-place-add-handle" aria-hidden="true" />
            <div className="mobile-place-add-content">
              <div className="mobile-place-add-header">
                <div className="mobile-place-add-header-main">
                  <div className="mobile-place-add-place-icon">
                    {selectedPlace.emoji}
                  </div>
                  <div className="mobile-place-add-place-info">
                    <h3>
                      {selectedPlace.name}
                    </h3>
                    <p>
                    <MapPin size={10} color="#3b82f6" style={{ marginTop: '1px', flexShrink: 0 }} />
                    <span style={{ overflow: 'hidden', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical' }}>{selectedPlace.loc}</span>
                    </p>
                  </div>
                </div>
                <div className="mobile-place-add-header-actions">
                  <button
                    type="button"
                    className="mobile-place-add-favorite"
                    onClick={() => toggleFavorite(selectedPlace)}
                    aria-label="즐겨찾기"
                    style={{ backgroundColor: selectedFavorite ? '#fee2e2' : '#f1f5f9', color: selectedFavorite ? '#ef4444' : '#9ca3af' }}
                  >
                    <Heart size={16} fill={selectedFavorite ? 'currentColor' : 'none'} />
                  </button>
                  <button
                    type="button"
                    className="mobile-place-add-close"
                    onClick={() => setSelectedPlace(null)}
                    aria-label="장소 정보 창 닫기"
                  >
                    <X size={18} />
                  </button>
                </div>
              </div>

              <PlaceBusinessDetails place={selectedPlace} />

              {!canAddSelectedPlaceToItinerary && (
                <TripRequiredEmptyState
                  viewMode="place"
                  isReadOnlyTrip={isReadOnlyTrip}
                  compact
                  onGoToTrips={() => {
                    setSelectedPlace(null);
                    setIsMobileHeaderHidden(false);
                    setActiveTripId(null);
                    setMobileRootTab('trips');
                    setViewMode('trips');
                    updateTabSnapshot('trips', { viewMode: 'trips', activeTripId: null });
                    setSidebarOpen(true);
                    if (windowSize.width < 768) setSheetMode('full');
                  }}
                />
              )}

              {canAddSelectedPlaceToItinerary && (
                <div style={{ backgroundColor: '#f8fafc', padding: '12px', borderRadius: '14px', border: '1px solid #f1f5f9' }}>
                  <div style={{ fontSize: '10px', fontWeight: '900', color: '#64748b', marginBottom: '8px' }}>일차 선택</div>
                  <div style={{ display: 'flex', gap: '6px', marginBottom: '12px', overflowX: 'auto', paddingBottom: '2px' }}>
                    <button
                      type="button"
                      onClick={(event) => {
                        event.preventDefault();
                        event.stopPropagation();
                        setActiveDay('reserve');
                      }}
                      style={{ flex: '0 0 auto', minWidth: '74px', padding: '8px 6px', borderRadius: '10px', border: '1px solid', borderColor: activeDay === 'reserve' ? '#f59e0b' : '#e2e8f0', backgroundColor: activeDay === 'reserve' ? '#fffbeb' : 'white', color: activeDay === 'reserve' ? '#d97706' : '#64748b', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}
                    >
                      예비 목록
                    </button>
                    {(itinerary || []).map((dayPlan, dayIndex) => {
                      const day = parseDay(dayPlan?.day) || dayIndex + 1;
                      return (
                        <button
                          type="button"
                          key={day}
                          onClick={(event) => {
                            event.preventDefault();
                            event.stopPropagation();
                            setActiveDay(day);
                          }}
                          style={{ flex: '0 0 auto', minWidth: '58px', padding: '8px 0', borderRadius: '10px', border: '1px solid', borderColor: activeDay === day ? '#2563eb' : '#e2e8f0', backgroundColor: activeDay === day ? '#eff6ff' : 'white', color: activeDay === day ? '#2563eb' : '#64748b', fontSize: '11px', fontWeight: '900', cursor: 'pointer' }}
                        >
                          {day}일차
                        </button>
                      );
                    })}
                  </div>

                  <div style={{ marginBottom: '12px' }}>
                    <label style={{ display: 'block', fontSize: '9px', fontWeight: '900', color: '#64748b', marginBottom: '6px' }}>
                      일정 표시 이름 (선택)
                    </label>
                    <input
                      type="text"
                      value={itineraryDisplayName}
                      onChange={(e) => setItineraryDisplayName(e.target.value)}
                      placeholder={selectedPlace.name || '예: 호텔 체크인'}
                      maxLength={80}
                      style={{ width: '100%', boxSizing: 'border-box', padding: '10px 12px', borderRadius: '10px', border: '1px solid #e2e8f0', fontSize: '12px', fontWeight: '700', outline: 'none' }}
                    />
                    <p style={{ margin: '5px 0 0', fontSize: '10px', color: '#94a3b8', lineHeight: 1.35 }}>
                      입력하지 않으면 검색된 장소명이 일정에 표시됩니다.
                    </p>
                  </div>

                  <ItineraryEmojiPicker value={itineraryEmoji} onChange={setItineraryEmoji} />

                  <PremiumTimeInput
                    label="도착 시간"
                    value={itineraryTime || '09:00'}
                    onChange={(val) => setItineraryTime(val)}
                  />

                </div>
              )}
            </div>
            {canAddSelectedPlaceToItinerary && (
              <button
                type="button"
                className="mobile-place-add-button"
                onClick={() => {
                  if (!activeDay) {
                    setModalConfig({
                      type: 'error',
                      title: '추가 위치 미선택',
                      message: '일차 또는 예비 목록을 먼저 선택해주세요.'
                    });
                    setShowCustomModal(true);
                    return;
                  }
                  addToItinerary(selectedPlace);
                  setSelectedPlace(null);
                }}
                style={{ minHeight: '44px', padding: '10px', backgroundColor: activeDay ? '#2563eb' : '#94a3b8', color: 'white', borderRadius: '10px', fontSize: '12px', fontWeight: '900', border: 'none', cursor: activeDay ? 'pointer' : 'not-allowed', boxShadow: activeDay ? '0 4px 12px rgba(37, 99, 235, 0.2)' : 'none', display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '5px', opacity: activeDay ? 1 : 0.7 }}
              >
                <PlusCircle size={16} />
                {activeDay === 'reserve' ? '예비 목록에 추가' : activeDay ? activeDay + '일차 일정에 추가' : '일차 또는 예비 목록을 선택해주세요'}
              </button>
            )}
          </div>
        </div>
      )}

      {!sidebarOpen && (
        <button 
          onClick={() => setSidebarOpen(true)}
          className="desktop-only"
          style={{ 
            position: 'fixed', bottom: '24px', left: '50%', transform: 'translateX(-50%)', 
            zIndex: 1100, backgroundColor: '#111827', color: 'white', border: 'none', 
            padding: '12px 24px', borderRadius: '30px', fontWeight: '900', fontSize: '13px',
            boxShadow: '0 10px 25px rgba(0,0,0,0.2)', display: 'flex', alignItems: 'center', gap: '8px',
            cursor: 'pointer', animation: 'fadeIn 0.3s ease'
          }}
        >
          <Menu size={16} /> 메뉴 열기
        </button>
      )}
      {savedScheduleDraft && !isReadOnlyTrip && (
        <ItineraryEditDialog
          draft={savedScheduleDraft}
          placeLabel={savedScheduleDraft.preview.name}
          placeAddress={savedScheduleDraft.preview.address}
          googleAttribution={savedScheduleDraft.preview.fromGoogle}
          title="저장 장소를 일정에 추가"
          submitLabel="일정에 추가"
          trips={tripGroups.flatMap(group => group.trips)}
          days={(trips.find(trip => trip.id === savedScheduleDraft.tripId)?.itinerary || []).map(plan => parseDay(plan.day))}
          timePicker={<ScrollTimeInput value={savedScheduleDraft.time} label="일정 시간 선택" compact inline
            onChange={time => setSavedScheduleDraft(current => ({ ...current, time }))} />}
          onChange={setSavedScheduleDraft}
          onClose={() => setSavedScheduleDraft(null)}
          onSave={({ day, ...fields }) => {
            const trip = trips.find(candidate => candidate.id === savedScheduleDraft.tripId);
            const place = withItineraryIcon(savedScheduleDraft.originalPlace, savedScheduleDraft.originalPlace.emoji || '📍');
            if (!appendItineraryPlace(trip, place, day, fields)) return;
            setSavedScheduleDraft(null);
            openItinerary(trip.id);
          }}
        />
      )}

      {editingTimeItem && (
        <ItineraryEditDialog
          draft={editingTimeItem}
          placeLabel={itineraryPlaceLabel(editingTimeItem.originalPlace)}
          days={itinerary.map(dayPlan => parseDay(dayPlan.day))}
          timePicker={<ScrollTimeInput value={editingTimeItem.time} label="일정 시간 선택" compact inline
            onChange={time => setEditingTimeItem(current => ({ ...current, time }))} />}
          onChange={setEditingTimeItem}
          onClose={() => setEditingTimeItem(null)}
          onSave={updates => {
            updateItineraryItem(editingTimeItem.sourceDay, editingTimeItem.id, updates, () => {
              if (updates.day === 'reserve') setActiveDay('reserve');
              setEditingTimeItem(null);
            });
          }}
        />
      )}

      {viewMode === 'budget' && !isReadOnlyTrip && actionExpense && (
        <ExpenseDialog title={confirmExpenseRemoval ? '지출 삭제' : '지출 작업'} onClose={closeExpenseActions} variant="actions">
          <p className="expense-action-title">{actionExpense.desc}</p>
          <div className="expense-action-list">
            {confirmExpenseRemoval ? <>
              <p>삭제하면 정산과 현금 지갑 잔액에 반영돼요.</p>
              <button type="button" className="is-destructive" onClick={() => runExpenseAction(() => deleteExpense(actionExpense.id))}>삭제 확인</button>
              <button type="button" onClick={() => setConfirmExpenseRemoval(false)}>취소</button>
            </> : <>
              <button type="button" onClick={() => runExpenseAction(() => startEditingExpense(actionExpense))}><Edit2 size={16} />지출 수정</button>
              <button type="button" disabled={actionExpensePosition === 0} onClick={() => runExpenseAction(() => moveExpense(actionExpense.id, -1))}><ChevronUp size={16} />위로 이동</button>
              <button type="button" disabled={actionExpensePosition === actionDayExpenses.length - 1} onClick={() => runExpenseAction(() => moveExpense(actionExpense.id, 1))}><ChevronDown size={16} />아래로 이동</button>
              <button type="button" className="is-destructive" onClick={() => setConfirmExpenseRemoval(true)}><Trash2 size={16} />지출 삭제</button>
            </>}
          </div>
        </ExpenseDialog>
      )}
      {viewMode === 'budget' && !isReadOnlyTrip && addingExpense && renderExpenseEditor(false)}
      {viewMode === 'budget' && !isReadOnlyTrip && editingExpense && expenseEditInput && renderExpenseEditor(true)}

      <style>{`
        @keyframes fadeIn {
          from { opacity: 0; }
          to { opacity: 1; }
        }
        @keyframes slideUp {
          from { transform: translateY(20px); opacity: 0; }
          to { transform: translateY(0); opacity: 1; }
        }
      `}</style>
      <style>{`
        @keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }
        @keyframes slideUp { from { transform: translateY(30px); opacity: 0; } to { transform: translateY(0); opacity: 1; } }
        @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
      `}</style>
      {nearbyOrderPreview && nearbyOrderPreview.tripId === activeTripId && !isReadOnlyTrip && viewMode === 'itinerary' && (
        <Suspense fallback={null}>
          <LazyNearbyOrderPreview
            preview={nearbyOrderPreview}
            getPoint={getPoint}
            blockedReason={itinerary.some(day => JSON.stringify(day) === nearbyOrderPreview.daySnapshot) ? '' : '일정이 변경되었습니다. 미리보기를 닫고 다시 정렬해주세요.'}
            onApply={applyNearbyOrder}
            onCancel={() => setNearbyOrderPreview(null)}
          />
        </Suspense>
      )}
      {/* Custom Modal (Success/Error) */}
      {showCustomModal && (
        <dialog ref={feedbackRef} className="trip-feedback-dialog" aria-label={modalConfig.title || '알림'}
          onCancel={() => setShowCustomModal(false)}>
          <div>
            <div style={{
              width: '64px', height: '64px', 
              backgroundColor: modalConfig.type === 'success' ? '#f0fdf4' : '#fef2f2', 
              borderRadius: '50%',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              color: modalConfig.type === 'success' ? '#22c55e' : '#ef4444', 
              margin: '0 auto 20px'
            }}>
              {modalConfig.type === 'success' ? <Check size={32} /> : <AlertCircle size={32} />}
            </div>
            <h3 style={{ fontSize: '20px', fontWeight: '900', color: '#0f172a', margin: '0 0 12px 0' }}>{modalConfig.title}</h3>
            <p style={{ fontSize: '15px', color: '#64748b', lineHeight: '1.6', margin: '0 0 32px 0', wordBreak: 'keep-all' }}>
              {modalConfig.message}
            </p>
            <button 
              type="button"
              aria-label="알림 닫기"
              onClick={() => setShowCustomModal(false)}
              style={{
                width: '100%', backgroundColor: modalConfig.type === 'success' ? '#0f172a' : '#ef4444', 
                color: 'white', border: 'none',
                padding: '16px', borderRadius: '16px', fontWeight: '800', fontSize: '15px',
                cursor: 'pointer', transition: 'all 0.2s'
              }}
            >
              확인
            </button>
          </div>
        </dialog>
      )}

      {/* JSON Paste Modal */}
      {showPasteModal && (
        <AiItineraryImportDialog
          value={pasteText}
          onChange={setPasteText}
          template={LLM_IMPORT_TEMPLATE}
          onCopyTemplate={copyImportTemplate}
          onImport={handlePasteImport}
          onFileImport={() => { setShowPasteModal(false); setPasteText(''); handleUploadJson(); }}
          onClose={() => { setShowPasteModal(false); setPasteText(''); }}
          isActive={!showCustomModal}
        />
      )}
    </div>
  );
}

export default App;
