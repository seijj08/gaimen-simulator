# アーティファクト版の HTML（名前だけのログイン）を、ID・パスワード方式に書き換える。
# 使い方: python -I dev/patch.py truck.html car.html
import sys

LOGIN_HTML = '''<div class="box" id="loginBox" style="margin-bottom:12px">
    <h3>ログイン<span class="id">Masuk</span></h3>
    <p style="font-size:15px">会社から受け取ったIDとパスワードを入力してください。練習した回数が記録されます。<span class="id">Masukkan ID dan kata sandi yang diberikan perusahaan. Jumlah latihan akan dicatat.</span></p>
    <form class="lg" id="loginForm"><input id="idIn" maxlength="20" placeholder="ID（例：YS0001）" autocomplete="username" autocapitalize="characters" spellcheck="false" aria-label="ID"><input id="pwIn" type="password" maxlength="40" placeholder="パスワード / Kata sandi" autocomplete="current-password" aria-label="パスワード"><button class="btn" id="loginGo" type="submit">ログイン<span class="id">Masuk</span></button></form>
    <p id="loginMsg" class="stopk" style="font-size:15px;margin:8px 0 0" role="alert"></p>
   </div>
   <div class="box soft hide" id="whoBox" style="margin-bottom:12px"><div class="whorow"><div>ログイン中 / Masuk sebagai：<b id="whoName"></b></div><button type="button" id="logout" class="btn ghost" style="min-height:36px;padding:2px 12px;font-size:14px">ログアウト<span class="id">Keluar</span></button></div>
    <div id="whoCount" style="font-size:14px;color:var(--sub);margin-top:4px"></div></div>
   '''

AUTH_JS = r'''const VK=document.title.includes('トラック')?'truck':'car';
let SES=GS.session(),expired=false;
const MSG={
 config:['接続先がまだ設定されていません。管理者に連絡してください。','Koneksi belum diatur. Hubungi admin.'],
 empty:['IDとパスワードを入力してください。','Masukkan ID dan kata sandi.'],
 wrong:['IDかパスワードが違います。','ID atau kata sandi salah.'],
 net:['通信できませんでした。電波を確認して、もう一度試してください。','Gagal terhubung. Periksa sinyal lalu coba lagi.'],
 expired:['ログインが無効になりました。もう一度ログインしてください。','Login tidak berlaku lagi. Silakan masuk kembali.']};
function loginMsg(k){const m=$('#loginMsg');m.innerHTML=k?`${esc(MSG[k][0])}<span class="id">${esc(MSG[k][1])}</span>`:''}
function localCounts(){try{return JSON.parse(localStorage.getItem('gs_local_'+VK+'_'+(SES?SES.login_id:''))||'{}')}catch(e){return{}}}
function showWho(){SES=GS.session();const lb=$('#loginBox'),wb=$('#whoBox');
 if(SES){lb.classList.add('hide');wb.classList.remove('hide');$('#whoName').textContent=`${SES.name}（${SES.login_id}）`;const c=localCounts();$('#whoCount').textContent=`この端末での練習回数 / Jumlah latihan di perangkat ini：本番 ${c.exam||0}回・練習 ${c.practice||0}回・場面別 ${c.scene||0}回`}
 else{lb.classList.remove('hide');wb.classList.add('hide');if(expired){expired=false;loginMsg('expired')}else if(!GS.ready())loginMsg('config')}}
function shake(el){el.focus();el.classList.add('need');setTimeout(()=>el.classList.remove('need'),450)}
let loggingIn=false;
async function login(ev){ev.preventDefault();if(loggingIn)return;const id=$('#idIn').value.trim(),pw=$('#pwIn').value.trim();
 if(!GS.ready()){loginMsg('config');return}
 if(!id||!pw){loginMsg('empty');shake(id?$('#pwIn'):$('#idIn'));return}
 loggingIn=true;const b=$('#loginGo');b.disabled=true;loginMsg('');
 try{const d=await GS.login(id,pw);if(d){$('#pwIn').value='';showWho()}else{loginMsg('wrong');shake($('#pwIn'))}}
 catch(e){loginMsg(e.code==='config'?'config':'net')}
 loggingIn=false;b.disabled=false}
$('#loginForm').addEventListener('submit',login);
$('#logout').onclick=()=>{GS.logout();$('#idIn').value='';$('#pwIn').value='';loginMsg('');showWho();$('#idIn').focus()};
showWho();
function record(mode,only){const k=mode==='exam'?'exam':only!=null?'scene':'practice';
 try{const c=localCounts();c[k]=(c[k]||0)+1;localStorage.setItem('gs_local_'+VK+'_'+(SES?SES.login_id:''),JSON.stringify(c))}catch(e){}
 showWho();GS.log(VK,k,only).then(ok=>{if(ok===false){GS.logout();expired=true;if(!$('#start').classList.contains('hide'))showWho()}})}
function needLogin(){if(GS.session())return false;showWho();scrollTo({top:0,behavior:'smooth'});shake($('#idIn'));return true}
'''

for path in sys.argv[1:]:
    s = open(path, encoding='utf-8').read()

    a = s.index('<div class="box" id="loginBox"')
    b = s.index('<div class="modes">')
    s = s[:a] + LOGIN_HTML + s[b:]

    a = s.index('<button class="btn ghost hide" id="adminBtn"')
    b = s.index('</button>', a) + len('</button>')
    s = s[:a] + s[b:]

    s = s.replace('<section id="admin" class="hide"></section>\n', '', 1)

    a = s.index('let DB=null')
    b = s.index("document.querySelectorAll('.mode[data-mode]')")
    s = s[:a] + AUTH_JS + s[b:]

    old = "$('#start').classList.remove('hide');blink(null);st=null"
    assert s.count(old) == 1
    s = s.replace(old, "$('#start').classList.remove('hide');showWho();blink(null);st=null")

    tag = '<script src="https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js"></script>'
    assert s.count(tag) == 1
    s = s.replace(tag, '<script src="config.js"></script>\n<script src="gs.js"></script>\n' + tag)

    for gone in ('nameIn', 'window.claude', 'adminBtn', 'openAdmin', 'gm_name'):
        assert gone not in s, (path, gone)
    open(path, 'w', encoding='utf-8', newline='').write(s)
    print('patched', path, len(s))
