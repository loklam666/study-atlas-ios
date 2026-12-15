"""Build a read-only catalogue. Only the demo inputs are checked in."""
import unicodedata
import json
from pathlib import Path
import sqlite3
import sys

def pack(x):
    return json.dumps(x, ensure_ascii=False,separators=(',',':')).encode()

def terms(row,meta):
    school=row.get('学校中文名','')
    canonical=meta.get("schoolNames",{}).get(school,school)
    values=[canonical,school,meta['aliases'].get(canonical,'')]
    values.extend(str(row.get(k,'')) for k in ('学校英文名','项目中文名','项目英文名','学院','专业方向','标签','项目曾用名','项目ID'))
    return ''.join(c for c in unicodedata.normalize('NFKD',''.join(values).casefold()) if c.isalnum())

def build(dest, rows, details, stats, logos, ranks, meta):
    dest=Path(dest)
    dest.parent.mkdir(parents=True,exist_ok=True)
    # Build a new file, never mutate any downloaded or active catalog.
    if dest.exists():
        raise FileExistsError(dest)
    con=sqlite3.connect(dest)
    try:
        con.executescript("""
        PRAGMA page_size=8192;
        CREATE TABLE metadata(key TEXT PRIMARY KEY, data BLOB NOT NULL);
        CREATE TABLE summaries(id TEXT PRIMARY KEY, summary BLOB NOT NULL, terms TEXT NOT NULL);
        CREATE TABLE details(id TEXT PRIMARY KEY, detail BLOB NOT NULL);
        CREATE VIEW programs AS SELECT s.id, s.summary, d.detail FROM summaries s JOIN details d ON d.id=s.id;
        CREATE TABLE icons(key TEXT PRIMARY KEY, bytes BLOB NOT NULL);
        CREATE TABLE admissions(id TEXT PRIMARY KEY, data BLOB NOT NULL);
        """)
        ids={r["项目ID"] for r in rows}
        assert '' not in ids and len(ids)==len(rows) and ids==set(details)
        assert all(x['学校中文名'] and (x.get('项目中文名') or x.get('项目英文名')) for x in rows)
        meta={**meta,'total':len(rows),'rankings':[dict(key=k.split(':')[0],year=int(k.split(':')[1])) for k in ranks]}
        con.executemany("INSERT INTO metadata VALUES(?,?)",[(k,pack(v)) for k,v in {'index':meta,**ranks}.items()])
        con.executemany("INSERT INTO summaries VALUES(?,?,?)",((row["项目ID"],pack(row),terms(row,meta)) for row in rows))
        con.executemany("INSERT INTO details VALUES(?,?)",((row["项目ID"],pack(details[row["项目ID"]])) for row in rows))
        con.executemany("INSERT INTO icons VALUES(?,?)", logos.items())
        con.executemany("INSERT INTO admissions VALUES(?,?)",((k,pack(v)) for k,v in stats.items() if k in ids))
        con.commit()
        assert con.execute("pragma integrity_check").fetchone()==('ok',)
        print("Catalogue verified",len(ids),"programmes",len(ids.intersection(stats)),"statistics",len(logos),"icons",len(ranks),"rank lists")
    finally:
        con.close()

def example(dest, repeat=1):
    schools=[
        ('弦港大学','Harbour University','中国香港','HU'),
        ('北川理工学院','North River Institute of Technology','美国','NRIT'),
        ('松山大学','Pinehill University','英国','PU'),
        ('澄湖大学','Clearwater University','美国','CU'),
        ('海湾艺术学院','Gulf College of Arts','英国','GCA'),
        ('星岛大学','Starlight University','新加坡','SU'),
        ('维林大学','Verde University','英国','VU'),
        ('南海大学','Southern Ocean University','澳大利亚','SOU'),
        ('林间大学','Woodlands University','加拿大','WU'),
        ('城中学院','City College','中国香港','CC')]
    shapes=[('商学院','金融科技硕士','MSc Financial Technology','金融科技'),
        ('商学院','风险管理与金融工程硕士','MSc Risk Management and Financial Engineering','金融工程'),
        ('工程学院','机器人与自主系统硕士','MSc Robotics and Autonomous Systems','机器人'),
        ('工程学院','计算与数据科学硕士','MSc Computational Data Science','计算机'),
        ('理学院','应用数学硕士','MSc Applied Mathematics','数学'),
        ('公共卫生学院','流行病学硕士','MSc Epidemiology','流行病学')]
    rows=[];details={};stats={};ranks={};pos={}
    for si,(school,english,region,abbr) in enumerate(schools):
        pos[school]={'qs':si+2}
        if region=='美国':pos[school]['us']=si
        for ix,(faculty,name,title,major) in enumerate(shapes[:(len(shapes)-si%3)]):
            uid='sample-%02d-%02d'%(si,ix)
            row={'项目ID':uid,'学校中文名':school,'学校英文名':english,'区域':region,'学院':faculty,
                 '项目中文名':name,'项目英文名':title,'QS排名':str(si+2),'专业方向':major,'院校分组':'综合类',
                 '入学时间':'9月','项目时长':'1 年','项目学费':{'中国香港':'HK$ 296,000','英国':'£ 35,000','美国':'US$ 54,000'}.get(region,'以官网为准'),
                 '语言要求':'雅思 7.0，单项不低于 6.5。托福 100。','录取机制':'轮次制','项目官网':'https://example.org/',
                 '项目摘要':'在实际项目中学习如何检验模型、解释数据并将研究成果应用到决策中。'}
            rows.append(row)
            details[uid]={'revision':1,'fields':{'申请时间':'2027 年秋季入学','培养目标':'关注定量推理与数据分析，将课堂方法应用到行业实践中。',
                '申请截止日期结构化':{'events':[{'date':'2026-11-01','kind':'open','label':'开放申请'},{'date':'2027-01-15','kind':'deadline','label':'第一轮截止'},{'date':'2027-03-20','kind':'deadline','label':'第二轮截止'}]},
                '申请要求':'持有相关专业学士学位，具备定量基础。\n准备个人陈述、推荐信及完整成绩单。',
                'GPA要求':'二等一学位或同等学历','标化考试要求':'可选交 GRE 或 GMAT',
                '课程设置说明':'完成四门核心课、两门方向课及个人研究项目。',
                '课程方向分栏':'通用基础；数据建模；风险管理',
                '课程列表':'高等统计学 / Advanced Statistics / 核心课程 / 通用基础\n数据结构与算法 / Algorithms and Data Structures / 核心课程 / 通用基础\n机器学习 / Machine Learning / 选修 / 数据建模\n定量风险管理 / Quantitative Risk Management / 选修 / 风险管理\n数据可视化 / Data Visualisation / 选修 / 数据建模#风险管理\n独立研究 / Independent Study / 项目'}} 
            if ix%3!=2:
                stats[uid]={'source':'示例资料，仅用于界面验收','url':'https://example.org/','outcomeLabel':'入学人数',
                    'groups':[{'label':label,'rows':[{'year':str(2021+k)+'/'+str(22+k),'applications':num,'offers':round(num*r),'outcome':round(num*r*.61)} for k,r in enumerate([.24,.36,.29,.42,[.72,.39,.58][si%3]-.1*i])]} for i,(label,num) in enumerate([('全体',825),('中国国籍',224)])]}
    for key in ['qs','the','arwu','usnews']:
        for year in [2027,2026,2025]:
            ranks[f'{key}:{year}']=[{'rank':j+2+(2027-year),'country':c,'matchedSchoolCn':s,'university':s,'abbreviation':u,'metrics':{'学术声誉':94-j,'师生比':87-j}} for j,(s,_,c,u) in enumerate(schools)]
    if repeat>1:
        # Exercise search and initial catalog restore at realistic scale without using real records.
        original=tuple(rows)
        for i in range(1,repeat):
            for item in original:
                old=item["项目ID"]
                key=f"{old}-{i}"
                group=i%20
                title=item["项目中文名"]+f" · {i}"
                rows.append({**item,"项目ID":key,"项目中文名":title,"学校中文名":item["学校中文名"]+f" {group}","学校英文名":item["学校英文名"]+f" {group}"})
                details[key]=details[old]
                if i<30 and old in stats:stats[key]=stats[old]
    build(dest,rows,details,stats,{},ranks,{'stamp':'2026-12-01T00:00:00Z','ranks':pos,'aliases':{s:u for s,_,_,u in schools}})

if __name__=='__main__':
    example(sys.argv[1], 200 if sys.argv[2:]==["--scale"] else 1)
