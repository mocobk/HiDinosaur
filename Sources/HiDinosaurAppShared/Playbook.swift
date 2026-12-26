import SwiftUI
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

public struct PlayButton: View {
    @ObservedObject var model: AppViewModel
    public init(model: AppViewModel) { self.model = model }
    public var body: some View {
        Button { model.showPlaybook = true } label: {
            HStack(spacing:7) {
                Image(systemName:"sparkles")
                Text("玩法")
                if let season = model.season {
                    Text(season).foregroundStyle(.white)
                        .frame(width:25,height:25).background(Color.jungle,in:Circle())
                }
            }
            .font(.system(size:15,weight:.heavy,design:.rounded))
            .padding(.horizontal,15).frame(height:44)
            .foregroundStyle(Color.dinoInk)
            .background(Color.mango,in:Capsule())
            .shadow(color:Color.dinoInk.opacity(0.15),radius:5,y:3)
        }.buttonStyle(SpringPress()).accessibilityLabel("互动玩法")
    }
}

public struct VoiceButton: View {
    @ObservedObject var model:AppViewModel
    public init(model:AppViewModel) { self.model = model }
    public var body:some View {
        Button { model.toggleVoice() } label: {
            Image(systemName:model.voiceError != nil ? "exclamationmark.triangle.fill" : (model.listening ? "mic.fill" : "mic.slash.fill"))
                .font(.system(size:18,weight:.bold))
                .foregroundStyle(model.listening ? Color.white : Color.dinoInk)
                .frame(width:44,height:44)
                .background(model.listening ? Color.jungle : Color.white.opacity(0.94),in:Circle())
                .shadow(color:.black.opacity(0.12),radius:5,y:3)
        }
        .buttonStyle(SpringPress())
        .accessibilityLabel("语音指令")
        .accessibilityValue(model.listening ? "开" : "关")
        #if os(macOS)
        .help(model.voiceError ?? (model.listening ? "关闭语音指令" : "开启语音指令"))
        #endif
    }
}

public struct Playbook: View {
    @ObservedObject var model: AppViewModel
    public init(model: AppViewModel) { self.model = model }
    private let colors: [Color] = [
        .red,.cyan,.blue,.orange,.green,.pink,.purple,.teal,.pink,.orange,.indigo,.blue,.purple,.pink,.gray
    ]
    public var body: some View {
        ZStack {
            if model.showPlaybook {
                Color.dinoInk.opacity(0.48).ignoresSafeArea()
                    .onTapGesture { model.showPlaybook = false }
                GeometryReader { proxy in
                    let wide = proxy.size.width > 610
                    let columns = wide ? 3 : 2
                    VStack(spacing:13) {
                        HStack(spacing:10) {
                            Image(systemName:"sparkles").foregroundStyle(Color.jungle)
                            Text("互动玩法")
                            Spacer()
                            Button { model.showPlaybook = false } label: {
                                Image(systemName:"xmark").font(.system(size:15,weight:.heavy))
                                    .frame(width:41,height:41).background(.white,in:Circle())
                            }.accessibilityLabel("关闭玩法")
                        }.font(.system(size:23,weight:.heavy,design:.rounded))
                        ScrollView {
                            VStack(alignment:.leading,spacing:14) {
                                Text(model.useSimulatedInput ? "演示模式可直接点按体验。打开摄像头后，还可以用动作触发。" : "主角跟着你做动作。试试下面的手势，也可以直接点按。")
                                    .font(.system(size:14,weight:.medium))
                                    .foregroundStyle(Color.dinoInk.opacity(0.8))
                                    .fixedSize(horizontal:false,vertical:true)
                                Label(model.voiceError ?? "可以直接说出玩法名称，也可以说「换场景」「拆礼物」「挥挥手」。收起面板后开始聆听，点麦克风开关语音。",systemImage:"mic.fill")
                                    .font(.system(size:13,weight:.semibold))
                                    .foregroundStyle(Color.jungle)
                                    .fixedSize(horizontal:false,vertical:true)
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:9),count:columns), spacing:9) {
                                    ForEach(Array(StageTrick.allCases.enumerated()),id:\.offset) { index,trick in
                                        tile(trick,index:index)
                                    }
                                }
                                VStack(spacing:12) {
                                    Toggle("四季自动切换",isOn:Binding(get:{model.season != nil},set:{model.controller.setSeasons($0); model.refresh()}))
                                        .accessibilityLabel("四季自动切换")
                                    if model.season != nil {
                                        Picker("每季时长",selection:Binding(get:{model.controller.seasonSeconds},set:{model.controller.setSeasonSeconds($0); model.refresh()})) {
                                            ForEach([15.0,30.0,60.0],id:\.self) { seconds in Text("\(Int(seconds)) 秒").tag(seconds) }
                                        }.pickerStyle(.segmented)
                                    }
                                    Toggle("随机玩法提示",isOn:Binding(get:{model.tipsEnabled},set:{model.controller.setTips($0);model.refresh()}))
                                    Toggle("背景音乐",isOn:$model.menuMusicEnabled)
                                    Toggle("互动音效",isOn:$model.effectsEnabled)
                                }.toggleStyle(.switch).tint(Color.jungle).font(.system(size:15,weight:.bold))
                                 .padding(15).background(.white,in:RoundedRectangle(cornerRadius:20))
                                Label("青绿是左手，金色是右手。点圣诞礼盒或用手接住，集齐三份开舞会。双手张开举到脸旁，轻转肩膀切换视角，放下双手停住。",systemImage:"rotate.3d")
                                    .font(.system(size:13,weight:.medium))
                                    .fixedSize(horizontal:false,vertical:true)
                            }.padding(.bottom,5)
                        }
                    }
                    .padding(wide ? 24 : 16)
                    .frame(width:min(proxy.size.width-22,700),height:min(proxy.size.height-24,wide ? 670 : 860))
                    .background(Color(red:1,green:0.986,blue:0.935),in:RoundedRectangle(cornerRadius:30))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                .transition(.opacity.combined(with:.scale(scale:0.96)))
                .foregroundStyle(Color.dinoInk)
                .buttonStyle(SpringPress())
            }
        }
        .animation(.easeOut(duration:0.2),value:model.showPlaybook)
    }
    private func tile(_ trick: StageTrick,index: Int) -> some View {
        Button {
            model.showPlaybook = false
            model.controller.perform(trick)
        } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    Image(systemName:trick.icon)
                        .foregroundStyle(colors[index]).font(.system(size:19,weight:.bold))
                    Text(trick.rawValue).font(.system(size:16,weight:.heavy)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                    if let cue = trick.cue {
                        MotionIcon(cue,height:20).padding(2).background(Color.dinoInk,in:RoundedRectangle(cornerRadius:7))
                    }
                }
                Text(trick.guide).font(.system(size:13,weight:.medium))
                    .foregroundStyle(Color.dinoInk.opacity(0.82)).lineLimit(2)
                    .minimumScaleFactor(0.88)
            }
            .frame(maxWidth:.infinity,minHeight:59,alignment:.leading)
            .padding(.horizontal,11).padding(.vertical,9)
            .background(colors[index].opacity(0.13),in:RoundedRectangle(cornerRadius:18))
        }.accessibilityLabel("触发"+trick.rawValue).accessibilityHint(trick.guide)
    }
}
