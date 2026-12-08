// MeetingScribe 官网场景讲解视频（约 60~75 秒）
// 画面素材 = 真实 App 截图（视频/截图/clean/），页面视频/pages/showcase.html
// 运行：cd 视频 && node "$SKILL/scripts/make.mjs" scenarios/meetingscribe.mjs
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const PAGE = pathToFileURL(path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'pages', 'showcase.html')).href

export default {
  id: 'meetingscribe',
  width: 1480,
  height: 860,
  steps: [
    {
      narration: '会开完了，录音还在躺着。MeetingScribe 把一段录音做成三件事：纪要、要素，还有合规复盘。',
      ops: [{ goto: PAGE }, { waitFor: '.shot' }, { wait: 1200 }]
    },
    {
      narration: '版本评审会，一分三十一秒，三位说话人。纪要自动给出概要、讨论要点、决议，和带负责人截止时间的待办表。',
      ops: [{ scrollTo: '#a1' }, { wait: 800 }]
    },
    {
      narration: '换成绩效谈话场景，八条要素自动抽出来，每条都带着原话和时间戳。',
      ops: [{ scrollTo: '#a2' }, { wait: 800 }]
    },
    {
      narration: '复盘页对照劳动合同法逐条检查：十二项检查、八项触发、四项高风险，公司视角和员工视角并排呈现。',
      ops: [{ scrollTo: '#a3' }, { wait: 800 }]
    },
    {
      narration: '补偿估算器里填好工龄和月薪，N、N加一、2N 三个数额一次算清。',
      ops: [{ scrollTo: '#a4' }, { wait: 800 }]
    },
    {
      narration: '转写精确到字级时间戳，说话人自动分离，还能直接搜索定位。',
      ops: [{ scrollTo: '#a5' }, { wait: 800 }]
    },
    {
      narration: '纪要、要素、复盘，一个 Mac 窗口全部完成。五点二元一次解锁，官网购买下载。',
      ops: [{ scrollTo: '#a6' }, { wait: 1500 }]
    }
  ]
}
