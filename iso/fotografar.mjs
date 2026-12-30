// Tira fotos dos paineis durante o teste (iso/testar-stack.sh), para conferir a
// olho que os graficos desenham. Usa o Chrome que ja vem na maquina do GitHub.
import puppeteer from 'puppeteer-core'

const { IP, GRAFANA_ADMIN_USER, GRAFANA_ADMIN_SENHA, PROVAS } = process.env
const navegador = await puppeteer.launch({
  executablePath: '/usr/bin/google-chrome',
  args: ['--no-sandbox'],
  defaultViewport: { width: 1600, height: 1250 },
})
const pagina = await navegador.newPage()
const basico = Buffer.from(`${GRAFANA_ADMIN_USER}:${GRAFANA_ADMIN_SENHA}`).toString('base64')
await pagina.setExtraHTTPHeaders({ Authorization: `Basic ${basico}` })
for (const [nome, caminho] of [['inicio', '/'], ['empresa', '/d/empresa?kiosk']]) {
  await pagina.goto(`http://${IP}:3000${caminho}`, { waitUntil: 'networkidle2', timeout: 90000 })
  await new Promise((pronto) => setTimeout(pronto, 8000))
  await pagina.screenshot({ path: `${PROVAS}/grafana-${nome}.png` })
}
await navegador.close()
