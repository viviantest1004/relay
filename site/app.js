(function () {
  'use strict';

  var STR = {
    ko: {
      navHow: '동작 방식',
      navSay: '명령',
      navInstall: '설치',
      navUse: '쓰는 법',
      navModels: '모델',
      releases: '릴리스',

      t1k: '화면 읽기',
      t1v: '이미 최신',
      t2k: '누르기 직전 다시 보기',
      t2v: '같은 자리, 같은 글자',
      t3k: '누르기',
      t3v: '사이드바 · 즐겨찾는 노래',
      t4k: '결과',
      t4v: '선택 확인 · 0.75초',
      tfoot: '실제 측정한 한 번의 기록입니다. 포인터는 움직이지 않았습니다.',

      speedLabel: '측정값',
      sp1: '애플 뮤직에서 홈과 즐겨찾는 노래를 번갈아 다섯 번',
      sp1v: '명령당 0.5–1.6초',
      sp2: '바뀐 화면 한 조각을 다시 읽기',
      sp2v: '0.05–0.11초',
      sp3: '누르기 직전 다시 보기',
      sp3v: '약 0.12초',
      sp4: '앱을 켠 뒤 화면 전체를 처음 읽기',
      sp4v: '약 2초',
      spNote: 'M2 맥북과 추론용 M4 Mac mini에서 잰 값입니다. 기기 한 대와 앱 몇 개에서 잰 것이라 정확도를 뜻하지는 않습니다.',

      title: '화면을 보고 대신 눌러 주는 맥 앱',
      lede1: '말하거나 입력하면 Relay가 화면에서 그 버튼을 찾아 누르고, 실제로 무엇이 바뀌었는지 확인해서 알려 줍니다.',
      lede2: '내 마우스와 키보드는 쓰던 그대로 쓸 수 있습니다. 음성 인식과 화면 이해는 직접 올린 모델에서 돌아가고, 외부 서비스로 보내지 않습니다.',
      download: '다운로드',
      source: 'GitHub에서 보기',
      meta: 'macOS 15.2 이상 · Apple 실리콘 · 0.12.0',

      howLabel: '동작 방식',
      how1n: '화면을 계속 읽습니다',
      how1d: '요청이 올 때 읽기 시작하지 않습니다. 화면에서 바뀐 부분만 원래 해상도로 다시 읽어, 보이는 글자와 위치를 항상 최신으로 갖고 있습니다.',
      how2n: '누르기 직전에 한 번 더 봅니다',
      how2d: '찾은 자리를 새로 찍어 같은 글자가 같은 곳에 있는지 확인한 다음에만 누릅니다. 달라졌으면 누르지 않고 다시 찾습니다.',
      how3n: '버튼처럼 보이는 것만 누릅니다',
      how3d: '대화 내용, 인용문, 입력 안내, 스크린샷 안에 같은 글자가 있어도 누르지 않습니다. 다른 창에 가려진 곳도 누르지 않습니다.',
      how4n: '보낸 것이 아니라 바뀐 것을 알려 줍니다',
      how4d: '선택됨, 메뉴 열림, 새 창, 앱 열림처럼 확인된 결과와 확인하지 못한 결과를 구분해서 표시합니다.',

      sayLabel: '이렇게 말합니다',
      say1: '보이는 이름으로 누르기',
      say2: '앱을 앞으로 가져와 그 안에서 이동',
      say3: '이어서 말한 다음 지시',
      say4: '브라우저를 지정해 사이트 열기',
      say5: '누르지 않고 위치만 표시',
      say6: '스크롤, 드래그, 키보드',
      say7: '짧은 질문과 계산',

      c1: '새 채팅 눌러 줘',
      c2: '애플 뮤직 홈',
      c3: '즐겨찾는 노래 가 봐',
      c4: '크롬에서 새 탭 열어서 유튜브 열어',
      c5: '검색 버튼 어디야?',
      c6: '아래로 세 줄 스크롤해 줘',
      c7: '12,500원의 15%',
      sayNote: '한국어, 영어, 일본어, 중국어, 스페인어, 프랑스어, 독일어를 비롯한 19개 언어로 지시할 수 있습니다. 누를 대상의 이름은 화면에 보이는 그대로 말하면 됩니다. 언어는 시스템 설정을 따르고, Relay 메뉴의 언어에서 바꿀 수 있습니다.',

      modLabel: '모델과 구축',
      modLead: '이름으로 누르는 기능은 모델 없이 동작합니다. 음성, 질문, 글자가 없는 아이콘은 아래 모델이 필요하고, 처리 위치로 고른 컴퓨터 한 대에서 돌아갑니다.',
      mh1: '하는 일', mh2: '모델', mh3: '도는 곳',
      m1j: '화면 글자 읽기', m1m: 'macOS에 들어 있는 글자 인식 · 받을 것 없음', m1w: '항상 이 Mac',
      m2j: '음성을 글자로', m2w: '처리 위치로 고른 컴퓨터',
      m3j: '화면 이해와 답변 · 다른 Mac', m3w: '처리 위치 Mac mini',
      m4j: '화면 이해와 답변 · 이 Mac', m4w: '처리 위치 이 Mac',
      modTogether: '같이 돌아가는 모델은 둘입니다. 음성 모델 하나와 화면 모델 하나를 엔진 하나가 함께 올립니다. 엔진은 그 컴퓨터 안에서만 열리고 네트워크에는 열리지 않습니다. 다른 Mac이 있으면 그쪽을 권합니다. 3B 화면 모델이 아이콘을 더 정확히 찾고, 쓰는 Mac이 가벼워집니다.',
      locLabel: '이 Mac 한 대로 구축',
      locLead: 'Ollama를 먼저 설치한 뒤 아래를 실행합니다. 파이썬 환경을 만들고, 음성 모델을 받고, 엔진을 복사하고, 화면 모델을 받습니다.',
      locAfter: '끝나면 Relay 메뉴의 처리 위치에서 이 Mac을 고릅니다. 엔진은 Relay가 알아서 켜고 끕니다.',
      sshLabel: '다른 Mac에 SSH로 연결해서 연산 맡기기',
      ssh1n: '연산할 Mac에서 원격 로그인을 켭니다',
      ssh1d: 'Mac mini 같은 두 번째 Mac의 시스템 설정 → 일반 → 공유에서 원격 로그인을 켭니다.',
      ssh2n: '그 Mac에 모델을 설치합니다',
      ssh2d: '그 Mac의 터미널에서, 또는 SSH로 들어가서 실행합니다. 음성 모델과 화면 모델을 받아 정해진 폴더에 둡니다.',
      ssh3n: '쓰는 Mac에서 연결합니다',
      ssh3d: '저장소 폴더에서 실행합니다. 첫 줄의 주소는 그 Mac의 사용자 이름과 주소로 바꿉니다. 엔진 파일을 보내고, 그쪽에서 엔진을 켜고, 두 Mac 사이에 SSH 통로를 열어 둡니다.',
      ssh4n: '처리 위치에서 Mac mini를 고릅니다',
      ssh4d: '이제 음성과 화면 사진은 그 SSH 통로 안으로만 오가고, 연산은 그 Mac에서 합니다.',
      sshNote: '잠자기 뒤처럼 연결이 끊기면 Connect-Mini.command를 다시 실행합니다. 비밀번호를 매번 묻지 않게 하려면 ssh-copy-id로 키를 한 번 등록해 두면 됩니다.',

      installLabel: '설치',
      st1n: '내려받아 압축을 풉니다',
      st1d: '위의 다운로드를 누르면 Relay.zip을 받습니다. 압축을 풀면 Relay.app이 나옵니다.',
      st2n: '처음 한 번 열기를 허용합니다',
      st2d: '공증을 받지 않은 빌드라 처음에는 macOS가 막습니다. 시스템 설정 → 개인정보 보호 및 보안에서 “그래도 열기”를 누르거나, 터미널에서 아래 명령을 실행하세요.',
      st3n: '권한 세 가지를 허용합니다',
      st3d: '시스템 설정 → 개인정보 보호 및 보안에서 화면 및 시스템 오디오 녹음, 손쉬운 사용, 마이크를 켭니다. Relay의 처리 위치 메뉴에서 현재 상태를 볼 수 있습니다.',
      st4n: '처리 위치를 고릅니다',
      st4d: '모델을 이 Mac에서 돌릴지, 같은 네트워크의 다른 Mac에서 돌릴지 고릅니다. 이름으로 누르는 기능은 이 단계 없이도 동작합니다.',
      st5n: '음성과 질문을 쓰려면 엔진을 준비합니다',
      st5d: '음성 모델과 화면 모델을 설치 스크립트로 받습니다.',
      st5link: '모델과 구축 보기',

      buildLabel: '소스에서 빌드',

      useLabel: '쓰는 법',
      use1n: '입력',
      use1d: '패널을 펼쳐 입력칸에 쓰고 Enter를 누릅니다. 명령을 보내면 입력 포커스를 바로 놓습니다.',
      use2n: '음성',
      use2d: '마이크를 한 번 누르면 일시정지할 때까지 듣습니다. 이름을 부르지 않아도 분명한 지시에는 반응하고, 주변 대화와 영상 소리는 걸러냅니다.',
      use3n: '멈추기',
      use3d: 'Esc를 빠르게 두 번 누르면 작업과 듣기가 멈춥니다. “멈춰”라고 말해도 됩니다. 패널을 닫으면 작업과 마이크, 화면 표시가 함께 끝납니다.',
      use4n: '표시',
      use4d: '동작할 때 작은 가상 커서와 클릭 물결이 보입니다. 실제 포인터는 움직이지 않습니다.',

      noteLabel: '알아 둘 점',
      n1n: '주 디스플레이만 봅니다',
      n1d: '다른 모니터와 가려진 창은 대상이 아닙니다.',
      n2n: '글자가 없는 아이콘은 느립니다',
      n2d: '보이는 글자로 먼저 찾습니다. 글자가 없으면 화면 모델을 거치므로 더 느리고 덜 정확합니다.',
      n3n: '앱마다 반응이 다릅니다',
      n3d: '일부 앱은 실제 포인터가 아닌 입력을 받지 않거나, 입력을 받으면 창을 앞으로 가져옵니다.',
      n4n: '개인정보',
      n4d: '화면은 이 Mac의 메모리에만 있고, 화면에 대한 질문을 할 때만 내 추론 컴퓨터로 보냅니다. 음성은 한 구간씩 보내며 저장하지 않습니다. 비밀번호는 입력하지 않습니다.'
    },
    en: {
      navHow: 'How it works',
      navSay: 'Commands',
      navInstall: 'Install',
      navUse: 'Using it',
      navModels: 'Models',
      releases: 'Releases',

      t1k: 'Reading the screen',
      t1v: 'already current',
      t2k: 'Looking again before the click',
      t2v: 'same place, same words',
      t3k: 'Click',
      t3v: 'sidebar · Favorite Songs',
      t4k: 'Result',
      t4v: 'selection confirmed · 0.75 s',
      tfoot: 'One real run, as measured. The pointer did not move.',

      speedLabel: 'Measured',
      sp1: 'Apple Music, Home and Favorite Songs back and forth, five commands',
      sp1v: '0.5–1.6 s per command',
      sp2: 'Re-reading one changed piece of the screen',
      sp2v: '0.05–0.11 s',
      sp3: 'The look before a click',
      sp3v: 'about 0.12 s',
      sp4: 'First full read of the screen after launch',
      sp4v: 'about 2 s',
      spNote: 'Measured on an M2 MacBook with an M4 Mac mini for inference. One machine and a few apps; this is not an accuracy rate.',

      title: 'A Mac app that looks at the screen and clicks for you',
      lede1: 'Say it or type it. Relay finds that control on the screen, presses it, and tells you what actually changed.',
      lede2: 'Your own pointer and keyboard stay yours. Speech recognition and screen understanding run on models you host, and nothing goes to an outside service.',
      download: 'Download',
      source: 'View on GitHub',
      meta: 'macOS 15.2 or later · Apple silicon · 0.12.0',

      howLabel: 'How it works',
      how1n: 'It reads the screen all the time',
      how1d: 'It does not start reading when a request arrives. Only the parts that changed are read again at full resolution, so the visible text and its position are always current.',
      how2n: 'It looks once more before it clicks',
      how2d: 'The spot is captured again, and the click is sent only if the same words are still in the same place. If not, nothing is pressed and the target is searched again.',
      how3n: 'It presses only what looks like a control',
      how3d: 'The same words inside a message, a quote, a placeholder or a screenshot are not a button. A spot covered by another window is never clicked.',
      how4n: 'It reports what changed, not what it sent',
      how4d: 'Selected, menu opened, new window, app in front: confirmed results are shown apart from results it could not confirm.',

      sayLabel: 'What you say',
      say1: 'press something by its visible name',
      say2: 'bring an app forward and go somewhere in it',
      say3: 'the next instruction, said right after',
      say4: 'open a site in a named browser',
      say5: 'point at it without clicking',
      say6: 'scroll, drag, keyboard',
      say7: 'short questions and arithmetic',

      c1: 'click New chat',
      c2: 'in Apple Music, click Home',
      c3: 'go to Favorite Songs',
      c4: 'open a new tab in Chrome and go to youtube',
      c5: 'where is the Search button?',
      c6: 'scroll down 3 lines',
      c7: '15% of 12,500',
      sayNote: 'Instructions work in 19 languages, including Korean, English, Japanese, Chinese, Spanish, French and German. Say the name of the thing to press exactly as it appears on the screen. Relay follows the system language, and you can change it under Language in the Relay menu.',

      modLabel: 'Models and setup',
      modLead: 'Clicking by name needs no model. Speech, questions and icons without text need the models below, and they run on the one computer you pick as host.',
      mh1: 'Job', mh2: 'Model', mh3: 'Runs on',
      m1j: 'Reading text on the screen', m1m: 'Text recognition built into macOS · nothing to download', m1w: 'always this Mac',
      m2j: 'Speech to text', m2w: 'the chosen host',
      m3j: 'Screen understanding and answers · second Mac', m3w: 'host Mac mini',
      m4j: 'Screen understanding and answers · this Mac', m4w: 'host This Mac',
      modTogether: 'Two models run together: the speech model and one screen model, both loaded by a single engine. The engine listens only inside that computer and is never open to the network. If you have a second Mac, use it. The 3B screen model finds icons more exactly, and the Mac you work on stays free.',
      locLabel: 'Set up on this Mac alone',
      locLead: 'Install Ollama first, then run the lines below. They create a Python environment, download the speech model, copy the engine and pull the screen model.',
      locAfter: 'When it finishes, pick This Mac as host in the Relay menu. Relay starts and stops the engine itself.',
      sshLabel: 'Hand the computing to another Mac over SSH',
      ssh1n: 'Turn on Remote Login on the Mac that will compute',
      ssh1d: 'On the second Mac, a Mac mini for example, open System Settings → General → Sharing and turn on Remote Login.',
      ssh2n: 'Install the models on that Mac',
      ssh2d: 'Run this in its Terminal, or after logging in over SSH. It downloads the speech model and the screen model into the expected folders.',
      ssh3n: 'Connect from the Mac you work on',
      ssh3d: 'Run this in the repository folder, with the user name and address of the other Mac on the first line. It sends the engine files, starts the engine there and keeps an SSH tunnel open between the two.',
      ssh4n: 'Pick Mac mini as host',
      ssh4d: 'From then on audio and screenshots travel only inside that SSH tunnel, and the computing happens on the other Mac.',
      sshNote: 'If the connection drops, after sleep for example, run Connect-Mini.command again. To avoid the password prompt each time, install your key once with ssh-copy-id.',

      installLabel: 'Install',
      st1n: 'Download and unzip',
      st1d: 'The Download button above gets Relay.zip. Unzip it to get Relay.app.',
      st2n: 'Allow it to open the first time',
      st2d: 'The build is not notarized, so macOS blocks it at first. Choose Open Anyway in System Settings → Privacy & Security, or run this in Terminal.',
      st3n: 'Grant three permissions',
      st3d: 'In System Settings → Privacy & Security, turn on Screen & System Audio Recording, Accessibility and Microphone. Relay’s host menu shows the current state.',
      st4n: 'Choose where the models run',
      st4d: 'On this Mac, or on another Mac on the same network. Pressing things by name works without this step.',
      st5n: 'Set up the engine for speech and questions',
      st5d: 'A setup script downloads the speech model and the screen model.',
      st5link: 'See Models and setup',

      buildLabel: 'Build from source',

      useLabel: 'Using it',
      use1n: 'Typing',
      use1d: 'Open the panel, type in the field and press Enter. Keyboard focus is released as soon as the command is sent.',
      use2n: 'Voice',
      use2d: 'Press the microphone once and it listens until you pause it. A clear instruction runs without a wake word; nearby conversation and video sound are filtered out.',
      use3n: 'Stopping',
      use3d: 'Press Esc twice quickly to stop the task and listening. Saying “멈춰” (stop) works too. Closing the panel ends the task, the microphone and every mark on screen.',
      use4n: 'What you see',
      use4d: 'A small virtual cursor and a click ripple appear while it acts. Your real pointer does not move.',

      noteLabel: 'Good to know',
      n1n: 'Main display only',
      n1d: 'Other monitors and covered windows are not targets.',
      n2n: 'Icons without text are slower',
      n2d: 'Targets are found by visible text first. Without text the request goes through the screen model, which is slower and less exact.',
      n3n: 'Apps differ',
      n3d: 'Some apps ignore input that does not come from the real pointer, or come to the front when they receive it.',
      n4n: 'Privacy',
      n4d: 'The screen stays in this Mac’s memory and goes to your inference computer only for a question about the screen. Audio is sent one utterance at a time and is not stored. Passwords are never typed.'
    }
  };

  var TITLE = {
    ko: 'Relay — 화면을 보고 대신 눌러 주는 맥 앱',
    en: 'Relay — a Mac app that looks at the screen and clicks for you'
  };

  var lang = 'ko';
  var btn = document.getElementById('langBtn');

  function paint() {
    var s = STR[lang];
    var nodes = document.querySelectorAll('[data-i18n]');
    for (var i = 0; i < nodes.length; i++) {
      var k = nodes[i].getAttribute('data-i18n');
      if (s[k] !== undefined) nodes[i].textContent = s[k];
    }
    document.documentElement.lang = lang;
    document.title = TITLE[lang];
    btn.textContent = (lang === 'ko') ? 'EN' : '한국어';
  }

  function setLang(next) {
    lang = (next === 'en') ? 'en' : 'ko';
    try { localStorage.setItem('relay.lang', lang); } catch (e) {}
    paint();
  }

  btn.addEventListener('click', function () { setLang(lang === 'ko' ? 'en' : 'ko'); });

  var saved = null;
  try { saved = localStorage.getItem('relay.lang'); } catch (e) {}
  if (!saved) {
    var nav = (navigator.language || 'ko').toLowerCase();
    saved = (nav.indexOf('ko') === 0) ? 'ko' : 'en';
  }
  setLang(saved);
})();
