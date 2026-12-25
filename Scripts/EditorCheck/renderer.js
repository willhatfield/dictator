const editor = document.querySelector('#editor')
const statusText = document.querySelector('#status')
const receipt = document.querySelector('#receipt')
let start
let count = 0
for (const button of document.querySelectorAll('button')) {
  button.addEventListener('mousedown', e => e.preventDefault())
  button.onclick = () => {
    if (button.id === 'clear') {
      editor.textContent = ''
      editor.focus()
      statusText.textContent = 'Test cleared'
      receipt.textContent = 'Awaiting input'
      count = 0
      return
    }
    if (document.activeElement !== editor) {
      statusText.textContent = 'Click the composer first.'
      return
    }
    start = performance.now()
    statusText.textContent = 'Checking…'
    window.check.request(button.id)
  }
}
window.check.onResponse(line => { statusText.textContent = line })
editor.addEventListener('input', event => {
  const text = editor.innerText
  receipt.textContent = ['Inputs ' + (++count),event.inputType,(performance.now()-start).toFixed(1)+' ms',
    text.length+' units', (text.match(/\n/g)||[]).length+' breaks', /[ \u00a0]$/.test(text)?'Ends in space':'No trailing space'].join(' · ')
})
